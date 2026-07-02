FROM rclone/rclone:latest
RUN apk add --no-cache curl
HEALTHCHECK --interval=2s --timeout=5s --retries=10 --start-period=5s \
    CMD curl -s -o /dev/null -w '%{http_code}' -X PROPFIND -u webdav-user:webdav123 http://localhost/ | grep -q 207
CMD ["serve", "webdav", "/data", "--addr", ":80", "--user", "webdav-user", "--pass", "webdav123", "-vv"]
