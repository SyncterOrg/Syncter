FROM alpine:3.20
RUN apk add --no-cache openssh-server shadow \
 && adduser -D -u 1001 -h /data/files -s /sbin/nologin syncter \
 && echo 'syncter:syncter-test-password' | chpasswd \
 && mkdir -p /data/files /run/sshd \
 && chown root:root /data \
 && chown -R syncter:syncter /data/files \
 && ssh-keygen -A
COPY sshd_config /etc/ssh/sshd_config
EXPOSE 22
CMD ["/usr/sbin/sshd", "-D", "-e"]
