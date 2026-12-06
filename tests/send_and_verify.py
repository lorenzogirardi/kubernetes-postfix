"""Send three messages through the relay and check what the sink got. Usage: send_and_verify.py <relay-host> <pubkey-b64>"""
import glob, os, smtplib, sys, time, base64
import dkim

relay, pub = sys.argv[1], sys.argv[2]
TXT = ('v=DKIM1; k=rsa; p=' + pub).encode()

def send(rcpt):
    m = ('From: alert@k8s.it\r\nTo: %s\r\nSubject: test %s\r\nDate: Sun, 06 Dec 2026 10:00:00 +0000\r\n'
         'Message-ID: <%d@k8s.it>\r\nX-Mailer: should-be-removed\r\n\r\nbody\r\n') % (rcpt, rcpt, time.time_ns())
    s = smtplib.SMTP(relay, 25, timeout=20)
    s.sendmail('alert@k8s.it', [rcpt], m)
    s.quit()

def sink():
    time.sleep(8)
    return [open(f, 'rb').read() for f in sorted(glob.glob('/out/*.eml'))]

fail = 0
def check(ok, what):
    global fail
    print(('ok   ' if ok else 'FAIL ') + what, flush=True)
    fail += 0 if ok else 1

send('user@example.org')                       # transport: example.org -> sink
send('lorenzo@k8s.it')                         # virtual alias -> user@example.org -> sink
send('nobody@elsewhere.net')                   # transport: * -> discard
msgs = sink()
check(len(msgs) == 2, 'sink received 2 messages (example.org, virtual alias), the third was discarded: got %d' % len(msgs))
for i, raw in enumerate(msgs):
    check(b'DKIM-Signature:' in raw and b's=tower' in raw and b'd=k8s.it' in raw, 'message %d has a DKIM-Signature (s=tower, d=k8s.it)' % i)
    check(dkim.verify(raw, dnsfunc=lambda name, timeout=5: TXT), 'message %d DKIM signature verifies against the public key' % i)
    check(b'X-Mailer' not in raw, 'message %d: X-Mailer removed by header_checks' % i)
sys.exit(1 if fail else 0)
