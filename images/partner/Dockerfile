# The external partner API (a mock, Python standard library only; not part of "our" Java system).
FROM python:3.13-alpine@sha256:758d04216452bb905dc25d2c34792b88c111eb4306b754a4cabb655293fca8a5
RUN apk add --no-cache iproute2 setpriv
COPY partner.py /srv/partner.py
