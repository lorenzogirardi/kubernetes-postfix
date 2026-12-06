# Postfix + OpenDKIM relay on the lg-base distroless image (no shell, no package manager in the image).
# Build context is this directory:   docker build -t lgirardi/kubernetes-postfix:<tag> docker/
#
# Same pattern as pytbak's `nettools` stage (flask-test-api/Dockerfile): the runtime image has no apt, so the software
# is installed in a Debian stage of the SAME release as the base, and only its files plus the shared libraries `ldd`
# lists are copied over, under /out, with the paths they have in the runtime image.
# Two additions the pattern needs for a daemon: libraries already carried by lg-base are NOT copied (the base is rebuilt
# weekly and has newer glibc/OpenSSL than this stage: copying them would downgrade it), and /etc/passwd + /etc/group are
# the base's own files plus the postfix/opendkim entries (a plain COPY of /etc would replace them).
ARG BASE_IMAGE=lgirardi/lg-base:20261129
ARG DEBIAN_TAG=trixie-20261104-slim

FROM ${BASE_IMAGE} AS base

FROM debian:${DEBIAN_TAG} AS build
ENV DEBIAN_FRONTEND=noninteractive
COPY --from=base /etc/passwd /etc/group /base/
COPY config/ /build/config/
RUN set -eu \
 && echo "postfix postfix/main_mailer_type select No configuration" | debconf-set-selections \
 && apt-get update -qq && apt-get -y -qq upgrade \
 && apt-get -y -qq install --no-install-recommends postfix opendkim \
 # configuration shipped in the image; master.cf from the package with chroot = n for every service (5th column)
 && install -m 0644 /build/config/main.cf /etc/postfix/main.cf \
 && install -m 0644 /build/config/opendkim.conf /etc/opendkim.conf \
 && printf 'postmaster root\n' > /etc/aliases # texthash format: key value, no colon \
 && awk 'BEGIN{OFS="\t"} /^[a-z0-9_]+[ \t]/ && NF>=8 {$5="n"} {print}' /usr/share/postfix/master.cf.dist > /etc/postfix/master.cf \
 # Postfix creates and fixes its own queue tree with `postfix check`: done here, where there is a shell
 && postfix -c /etc/postfix check \
 && mkdir -p /out/usr/sbin /out/usr/lib /out/etc /out/var/spool /out/var/lib \
 && cp -a /usr/lib/postfix /out/usr/lib/ \
 && cp -a /usr/sbin/postfix /usr/sbin/postqueue /usr/sbin/postdrop /usr/sbin/postconf /usr/sbin/postmap /usr/sbin/postcat /usr/sbin/postsuper /usr/sbin/postlog /usr/sbin/opendkim /out/usr/sbin/ \
 && cp -a /etc/postfix /etc/opendkim.conf /etc/aliases /out/etc/ \
 && cp -a /var/spool/postfix /out/var/spool/ && cp -a /var/lib/postfix /out/var/lib/ \
 # identities: the base's files plus ours (same ids as the queue files copied above); `nobody` is Postfix's default_privs
 && { cat /base/passwd; getent passwd postfix opendkim nobody | sed 's#:/usr/sbin/nologin$#:/sbin/nologin#'; } > /out/etc/passwd \
 && { cat /base/group; getent group postfix postdrop opendkim nogroup; } > /out/etc/group \
 # shared libraries: everything ldd lists for our binaries, except what lg-base already has
 && for b in $(find /out/usr/sbin /out/usr/lib/postfix -type f); do \
      head -c4 "$b" | grep -q ELF || continue; ldd "$b" | awk '$3 ~ /^\// {print $3}'; \
    done | sort -u > /tmp/libs \
 && while read -r lib; do \
      pkg="$(dpkg -S "$(readlink -f "$lib")" | cut -d: -f1 | head -n1)"; \
      case " libc6 libgcc-s1 libstdc++6 zlib1g libssl3t64 libzstd1 " in *" $pkg "*) continue ;; esac; \
      d="/out$(readlink -f "$(dirname "$lib")")"; mkdir -p "$d"; cp -L "$lib" "$d/$(basename "$lib")"; \
      echo "$pkg" >> /tmp/pkgs; \
    done < /tmp/libs \
 # package records, the convention distroless uses (/var/lib/dpkg/status.d): without them Trivy and SBOM tools see
 # nothing of what was copied and report a clean image that is not clean
 && mkdir -p /out/var/lib/dpkg/status.d \
 && for pkg in postfix opendkim $(sort -u /tmp/pkgs); do dpkg-query -s "$pkg" > "/out/var/lib/dpkg/status.d/$pkg"; done \
 && echo "extra libraries:" && ls /out/usr/lib/*-linux-gnu | head -60

FROM ${BASE_IMAGE}
ARG DEBIAN_TAG
LABEL org.opencontainers.image.title="kubernetes-postfix" \
      org.opencontainers.image.description="Postfix and OpenDKIM relay on the lg-base distroless image" \
      org.opencontainers.image.source="https://github.com/lorenzogirardi/kubernetes-postfix" \
      org.opencontainers.image.base.name="lgirardi/lg-base" \
      io.k8s.it.debian="${DEBIAN_TAG}"
COPY --from=build /out/ /
EXPOSE 25/tcp
# Exception to the non-root rule (runbook, section "Exceptions"): Postfix `master` must start as root to bind port 25
# and to run each service as the postfix user. The Pod drops every capability except the ones in the Deployment.
USER 0:0
# -i: init mode, master stays in the foreground as PID 1 and keeps stdout. One process per container: OpenDKIM is
# a second container of the same Pod with command /usr/sbin/opendkim.
ENTRYPOINT ["/usr/lib/postfix/sbin/master", "-i"]
