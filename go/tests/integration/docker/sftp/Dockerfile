FROM alpine:latest

RUN apk add --no-cache openssh-server openssh-sftp-server bash

RUN adduser -D -s /bin/sh backup-user && \
    echo "backup-user:backup123" | chpasswd

RUN ssh-keygen -A

RUN su - backup-user -c "ssh-keygen -t rsa -b 4096 -N '' -f /home/backup-user/.ssh/id_rsa" && \
    cp /home/backup-user/.ssh/id_rsa.pub /home/backup-user/.ssh/authorized_keys && \
    chmod 600 /home/backup-user/.ssh/authorized_keys && \
    chown -R backup-user:backup-user /home/backup-user/.ssh

RUN ssh-keygen -t rsa -b 4096 -N "keypass123" -f /home/backup-user/.ssh/id_rsa_passphrase
RUN cat /home/backup-user/.ssh/id_rsa_passphrase.pub >> /home/backup-user/.ssh/authorized_keys

RUN mkdir -p /run/sshd

RUN mkdir -p /srv/data && chown backup-user:backup-user /srv/data

COPY sshd_config /etc/ssh/sshd_config

EXPOSE 22
CMD ["/usr/sbin/sshd", "-D", "-e"]
