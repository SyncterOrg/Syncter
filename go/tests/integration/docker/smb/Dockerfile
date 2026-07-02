FROM alpine:latest

RUN apk add --no-cache samba samba-common-tools bash

RUN adduser -D -h /share backup-user && \
    echo -e "backup123\nbackup123" | smbpasswd -a backup-user && \
    mkdir -p /share && \
    chown backup-user:backup-user /share

COPY smb.conf /etc/samba/smb.conf

EXPOSE 445 139
CMD ["smbd", "--no-process-group", "-F", "-d", "1"]
