FROM alpine:3.20

RUN apk add --no-cache socat

COPY scripts/socket-http-proxy.sh /opt/nas/bin/socket-http-proxy
RUN chmod 0555 /opt/nas/bin/socket-http-proxy

ENTRYPOINT []
