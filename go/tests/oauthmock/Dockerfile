FROM golang:1.25-alpine AS build
WORKDIR /src
COPY server.go ./server.go
COPY cmd ./cmd
RUN printf 'module github.com/SyncterOrg/Syncter/go/tests/oauthmock\n\ngo 1.25\n' > go.mod && \
    CGO_ENABLED=0 go build -o /oauthmock ./cmd

FROM alpine:3.22
RUN adduser -D -H -u 10001 oauthmock
COPY --from=build /oauthmock /usr/local/bin/oauthmock
USER oauthmock
EXPOSE 8081
ENTRYPOINT ["/usr/local/bin/oauthmock"]
