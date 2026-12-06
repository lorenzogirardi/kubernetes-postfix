# kubernetes-postfix

Postfix + OpenDKIM mail relay for Kubernetes, on the `lg-*` distroless base image
([ACT-lg-baseimg](https://github.com/lorenzogirardi/ACT-lg-baseimg)): no shell, no package manager in the image.
Every security fix to glibc, OpenSSL, tzdata or the CA bundle comes from a new `lg-base`, not from this repository.

## How the image is built

`docker/Dockerfile`, build context `docker/`:

```bash
docker build -t lgirardi/kubernetes-postfix:<tag> docker/
tests/test-image.sh lgirardi/kubernetes-postfix:<tag>      # end to end, see below
```

Same pattern as pytbak's `nettools` stage: Debian (same release as the base) installs `postfix` and `opendkim`; only
their files and the shared libraries `ldd` lists are copied onto `lg-base`. Three rules the pattern needs for a daemon:

1. **Libraries `lg-base` already carries (libc, libssl, libstdc++, zlib, libzstd, libgcc) are not copied.** The base is
   rebuilt weekly and is newer than the build stage: copying them would downgrade it and would move their fixes out of the base.
2. **`/etc/passwd` and `/etc/group` are the base's own files plus the `postfix`, `opendkim`, `nobody` entries.** A plain
   `COPY` of `/etc` would replace them.
3. **Every copied package leaves its record in `/var/lib/dpkg/status.d/`.** Without it Trivy sees only the base
   (10 packages) and reports a clean image that is not clean; with it, 35.

No shell means: no `postmap` (maps are `texthash:`), no `rsyslog` (`maillog_file = /dev/stdout`), no `supervisord`
(one process per container: Postfix `master` as PID 1, OpenDKIM as a second container of the Pod), no `postStart` hook,
no `postfix reload` (it is a shell script: `kubectl rollout restart` or `kill -HUP 1` from an ephemeral container).

**Root, minimised.** Postfix `master` is hard-coded to refuse to run unless uid 0 (`fatal: the master command is
reserved for the superuser`; verified by running it as 65532, no setting avoids it). The postfix container runs as
uid 0 with `allowPrivilegeEscalation: false`, every capability dropped and only `SETUID`, `SETGID`, `NET_BIND_SERVICE`,
`DAC_OVERRIDE` added (the minimum `tests/test-image.sh` proves works). Where the node supports user namespaces,
`hostUsers: false` makes that uid 0 unprivileged on the node (see the comment in the Deployment). OpenDKIM runs as
65532 with no capabilities and a read-only filesystem.

**Libraries only Postfix needs** (ICU, libdb, ...) are not in `lg-base`: a base rebuild does not fix them. Rebuild this
image on a schedule (weekly, after the Sunday base build).

## Test

`tests/test-image.sh <image>` runs the image as it runs in the Pod (Postfix container + OpenDKIM container sharing one
network namespace) against a sink SMTP server, and checks: no shell or apt in the image; both containers stay up;
`example.org` mail is delivered, a virtual alias is expanded and delivered, everything else goes to `discard`; every
delivered message carries a DKIM signature that verifies against the public key; `header_checks` removed `X-Mailer`.
It needs Docker and internet (pip, `alpine/openssl`). Verified on linux/amd64 and linux/arm64.

## Kubernetes

`kubernetes/` has the manifests with placeholders (`YOUR_DOMAIN`...). Moving from the Debian image (v0.4 and older) to
this one needs the ConfigMap changes too: `hash:` maps become `texthash:`, `maillog_file`, OpenDKIM without
`UserID`/`PidFile`/syslog, and the Deployment with two containers instead of `postStart` + `supervisorctl`.

---

Long story short my vps provider changed the ammount for the small instance from 1$ to 3$,   
so i took the advantage to switch my postfix service from cloud to onprem.  

Why, since the world is moving to cloud ?  
Because my own domain is used just for alerting and small other stuff and 3$ month is crazy :)  
Anyway i'll lost some good stuff like static ip and possibility ti have a ptr dns.   
Shit happens it's just for my stuff.   

  

However we have 3 different topics to describe in this project 
- what is an email 
- postfix configuration
- postfix in kubernetes  
  
  
## what is an email 
Send email sometimes is a dedicated work in an enterprise company.  
There are many aspect to consider , not only infrastructure , like che segmentation of domains strategy,  
email answer engagement and each isp is using a different threashold to mark your email as a spam,  
however now we will focus only on the generic configuration with some minimum requirements.  

Here some topic that you probably know:  
- TLS (add an encrypted connection in delivery)
- Sender-Id (mostly used for microsoft ecosystem)
- PTR record (used to check the corrispondence of a real smtp)
- SPF record (used on TXT level to define an whitelist of "smtp allowed to ...")  
- Dkim (a private and public certificate to match the smtp and emails)
- Dmarc (a mix with SPF and Dkim to protect the domain from unauthorized use )  




## postfix configuration
  
The second one is more related to middleware behaviour  
i have a domain "example.com" and i'd like to  

- receive email from and to this domain  
- have catchall system to do not configure any email account but using everything  a@example.com, b@example.com, whatever@example.com
- relay all the emails to my gmail account  
- reject the email that are tried to sent outside my chosed domains


For all those topics the main configuration is in virtual and transport map in *postfix*  
There are some articles in internet, i'll avoid to reinvent hot water with the explanation.   




## postfix in kubernetes

just as recap this was the configuration in the cloud vps  

![vps](https://res.cloudinary.com/ethzero/image/upload/v1598366463/misc/vps.png "vps")

now i just whitched the MX to my own microk8s lab  

![microk8s](https://res.cloudinary.com/ethzero/image/upload/v1598366465/misc/microk8s.png "microk8s")  

However , inside the box a lot of implementation way can be taken  

### Scenario 1:  
you can build an image for each dedicate purpose
- postfix
- rsyslog
- opendkim
- tls

### Scenario 2:  
looking the configuration adopted in *Scenario 1* , you can add an ingress tcp forward where  
you can also add a tls layer with cert-manager (the new kube-lego).

### Scenario 3:  
*Scenario 2* plus external storage for logs  
etc etc   

### Scenario Lazy:  
Embedded docker images with all you need with a node port (used only because i have a standalone kubernetes node).  


Well having everything in one single container the docker image reflect the pachage used in a virtual machine

```
FROM debian:buster
MAINTAINER lgirardi <l@k8s.it>

EXPOSE 25/tcp

RUN apt-get -y update && apt-get -yq install \
	postfix \
	bsd-mailx \
	opendkim \
	opendkim-tools \
	sasl2-bin \
	rsyslog \
        supervisor


# Add files
ADD run.sh /opt/run.sh

# Run
CMD /opt/run.sh;/usr/bin/supervisord -c /etc/supervisor/supervisord.conf
```

where the ```run.sh``` is the supervisord daemon managing the process.
- postfix
- rsyslog
- opendkim  


The structure used is done to leave the configuration as a configmap and secrets  
this will help in case you have to tune your system whiout regenerate the images that
honestly make no sense to be build each deploy.  

As you see the deployment files has a huge number of volumes  

```
apiVersion: apps/v1
kind: Deployment
metadata:
  name: postfix
  namespace: postfix
spec:
  replicas: 1
  strategy:
    type: RollingUpdate
  revisionHistoryLimit: 10
  selector:
    matchLabels:
      app: postfix
  template:
    metadata:
      labels:
        app: postfix
    spec:
      containers:
      - name: postfix
        image: lgirardi/kubernetes-postfix:v0.2
        lifecycle:
          postStart:
            exec:
              command: [ "bin/bash", "-c", "postmap /etc/postfix/virtual && postmap /etc/postfix/transport && supervisorctl restart postfix" ]
        securityContext:
          capabilities:
            add:
            - NET_ADMIN
        ports:
        - name: smtp
          containerPort: 25
        volumeMounts:
        - name: opendkim-key
          mountPath: /etc/mail/dkim-k8s/keys/YOUR_DOMAIN/YOUR_DOMAIN.private
          subPath: opendkim-key
        - name: ca-crt
          mountPath: /etc/postfix/tls/ca.crt
          subPath: ca-crt
        - name: ca-key
          mountPath: /etc/postfix/tls/ca.key
          subPath: ca-key
        - name: postfix-transport
          mountPath: /etc/postfix/transport
          subPath: transport
        - name: postfix-virtual
          mountPath: /etc/postfix/virtual
          subPath: virtual
        - name: postfix-headerchecks
          mountPath: /etc/postfix/header_checks
          subPath: header_checks
        - name: postfix-maincf
          mountPath: /etc/postfix/main.cf
          subPath: main.cf
        - name: postfix-opendkimconf
          mountPath: /etc/opendkim.conf
          subPath: opendkim.conf
        - name: postfix-keytable
          mountPath: /etc/opendkim/KeyTable
          subPath: KeyTable
        - name: postfix-signingtable
          mountPath: /etc/opendkim/SigningTable
          subPath: SigningTable
        - name: postfix-trustedhosts
          mountPath: /etc/opendkim/TrustedHosts
          subPath: TrustedHosts
      volumes:
        - name: postfix-transport
          configMap:
            name: postfix-conf
            items:
            - key: transport
              path: transport
        - name: postfix-virtual
          configMap:
            name: postfix-conf
            items:
            - key: virtual
              path: virtual
        - name: postfix-headerchecks
          configMap:
            name: postfix-conf
            items:
            - key: header_checks
              path: header_checks
        - name: postfix-maincf
          configMap:
            name: postfix-conf
            items:
            - key: main.cf
              path: main.cf
        - name: postfix-opendkimconf
          configMap:
            name: postfix-conf
            items:
            - key: opendkim.conf
              path: opendkim.conf
        - name: postfix-keytable
          configMap:
            name: postfix-conf
            items:
            - key: KeyTable
              path: KeyTable
        - name: postfix-signingtable
          configMap:
            name: postfix-conf
            items:
            - key: SigningTable
              path: SigningTable
        - name: postfix-trustedhosts
          configMap:
            name: postfix-conf
            items:
            - key: TrustedHosts
              path: TrustedHosts
        - name: opendkim-key
          secret:
            secretName: postfix-secret
        - name: ca-crt
          secret:
            secretName: postfix-secret
        - name: ca-key
          secret:
            secretName: postfix-secret
```

Here we have the configuration for:
- main.cf
- transport
- virtual
- header_checks 
- opendkim.conf
- KeyTable
- SigningTable
- TrustedHosts


You can change this aspect , is mostly related to the infrastructure where you fit the pod  
and the company CI/CD  


__**Remember to ADD your right values inside secrets and configmap where you have CAPS like ```YOUR_DOMAIN```**__  


running the *apply* on kubernetes folder you will have the pod running  
```postfix        postfix-7d664f786c-rmf54                   1/1     Running   0          29m```

and loogking the logs i can see

![postfixlog](https://res.cloudinary.com/ethzero/image/upload/v1598369032/misc/postfixlog.png "postfixlog")  
  
    

The  ```key data is not secure``` just a working because i've enabled this option in the configmap ```RequireSafeKeys false```  
but the certificate is applied ``` opendkim[22]: 91E522A000C: DKIM-Signature field added```   


Last one is the check on the client side with the righ options enabled  

![clientemail](https://res.cloudinary.com/ethzero/image/upload/v1598368835/misc/emailoption.png "clientemail")  



## Conclusion

You can add postfix infrastructure to kubernetes with no problems at all ,  
this project is a *prototype* , in a production infrastructure you can work around this to let it rock solid and scalable





