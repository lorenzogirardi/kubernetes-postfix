#!/bin/bash
# End-to-end test of the image, as it runs in the Pod: Postfix container + OpenDKIM container sharing one network
# namespace, a sink SMTP server standing in for the outside world. Needs Docker and internet (pip, openssl image).
# Usage: tests/test-image.sh lgirardi/kubernetes-postfix:tag
set -euo pipefail
IMG="${1:?image}"
# Capabilities of the postfix container: the minimum that was proven to work (see kubernetes/005-postfix-dpl.yaml)
CAPS="${CAPS:-SETUID SETGID NET_BIND_SERVICE DAC_OVERRIDE}"
CAPFLAGS=""; for c in $CAPS; do CAPFLAGS="$CAPFLAGS --cap-add $c"; done
cd "$(dirname "$0")"
T="$(mktemp -d)"; trap 'docker rm -f kp-sink kp-postfix kp-opendkim >/dev/null 2>&1 || true; docker network rm kp-net >/dev/null 2>&1 || true; rm -rf "$T"' EXIT
pass() { echo "ok   $*"; }
fail() { echo "FAIL $*" >&2; exit 1; }

# --- static: what makes it distroless -----------------------------------------------------------------------
listing=$(docker export "$(docker create "$IMG" /x)" | tar -t)
for f in bin/sh bin/bash usr/bin/apt usr/bin/dpkg; do ! grep -qx "$f" <<<"$listing" || fail "image contains /$f"; done
pass "no shell, no package manager"
[ "$(docker inspect -f '{{.Config.User}}' "$IMG")" = "0:0" ] && pass "runs as root (documented exception, capabilities dropped in the Pod)"

# --- fixtures ------------------------------------------------------------------------------------------------
docker run --rm alpine/openssl genrsa 2048 > "$T/tower.private" 2>/dev/null
PUB=$(docker run --rm -i alpine/openssl rsa -pubout -outform DER < "$T/tower.private" 2>/dev/null | base64 | tr -d '\n')
chmod 644 "$T/tower.private"
cat > "$T/main.cf" <<CF
compatibility_level = 3.10
myhostname = tower.test
mydomain = k8s.it
inet_interfaces = all
inet_protocols = ipv4
mynetworks = 0.0.0.0/0
mydestination = localhost
alias_maps = texthash:/etc/aliases
alias_database =
virtual_alias_domains = k8s.it
virtual_alias_maps = texthash:/etc/postfix/virtual
transport_maps = texthash:/etc/postfix/transport
smtpd_recipient_restrictions = permit_mynetworks, reject_unauth_destination
smtpd_milters = inet:127.0.0.1:8891
non_smtpd_milters = \$smtpd_milters
milter_default_action = accept
header_checks = regexp:/etc/postfix/header_checks
maillog_file = /dev/stdout
smtp_tls_security_level = none
CF
printf 'lorenzo@k8s.it user@example.org\n' > "$T/virtual"
printf 'example.org smtp:[kp-sink]:1025\n*           discard:\n' > "$T/transport"
printf '/^X-Mailer:/ IGNORE\n' > "$T/header_checks"
printf 'Syslog no\nLogWhy yes\nMode sv\nSocket inet:8891@127.0.0.1\nCanonicalization relaxed/relaxed\nDomain k8s.it\nSelector tower\nKeyTable /etc/opendkim/KeyTable\nSigningTable refile:/etc/opendkim/SigningTable\nInternalHosts refile:/etc/opendkim/TrustedHosts\nExternalIgnoreList refile:/etc/opendkim/TrustedHosts\nRequireSafeKeys false\nOversignHeaders From\n' > "$T/opendkim.conf"
printf 'tower._domainkey.k8s.it k8s.it:tower:/keys/tower.private\n' > "$T/KeyTable"
printf '*@k8s.it tower._domainkey.k8s.it\n' > "$T/SigningTable"
printf '127.0.0.1\n0.0.0.0/0\n' > "$T/TrustedHosts"
mkdir -p "$T/out"; chmod 777 "$T/out"

# --- run -----------------------------------------------------------------------------------------------------
docker network create kp-net >/dev/null
docker run -d --name kp-sink --network kp-net -v "$PWD/sink.py:/sink.py:ro" -v "$T/out:/out" python:3.13-slim \
  sh -c 'pip install -q aiosmtpd >/dev/null 2>&1 && python /sink.py' >/dev/null
docker run -d --name kp-postfix --network kp-net \
  --cap-drop ALL $CAPFLAGS \
  -v "$T/main.cf:/etc/postfix/main.cf:ro" -v "$T/virtual:/etc/postfix/virtual:ro" -v "$T/transport:/etc/postfix/transport:ro" \
  -v "$T/header_checks:/etc/postfix/header_checks:ro" "$IMG" >/dev/null
docker run -d --name kp-opendkim --network container:kp-postfix --user 65532:65532 --cap-drop ALL \
  -v "$T/opendkim.conf:/etc/opendkim.conf:ro" -v "$T/KeyTable:/etc/opendkim/KeyTable:ro" -v "$T/SigningTable:/etc/opendkim/SigningTable:ro" \
  -v "$T/TrustedHosts:/etc/opendkim/TrustedHosts:ro" -v "$T/tower.private:/keys/tower.private:ro" \
  --entrypoint /usr/sbin/opendkim "$IMG" -f -x /etc/opendkim.conf >/dev/null
for i in $(seq 1 30); do docker logs kp-sink 2>&1 | grep -q 'sink ready' && break; sleep 2; done
sleep 3
[ "$(docker inspect -f '{{.State.Running}}' kp-postfix)" = true ] || { docker logs kp-postfix; fail "postfix is not running"; }
[ "$(docker inspect -f '{{.State.Running}}' kp-opendkim)" = true ] || { docker logs kp-opendkim; fail "opendkim is not running"; }
pass "postfix (root, capabilities: $CAPS) and opendkim (65532, no capabilities) are running"

docker run --rm --network kp-net -v "$PWD/send_and_verify.py:/t.py:ro" -v "$T/out:/out" python:3.13-slim \
  sh -c 'pip install -q dkimpy >/dev/null 2>&1 && python /t.py kp-postfix '"$PUB" || { docker logs kp-postfix | tail -30; docker logs kp-opendkim | tail; fail "mail flow"; }
docker logs kp-postfix 2>&1 | grep -q 'discard' && pass "log shows the discard transport used"
echo "all image tests passed"
