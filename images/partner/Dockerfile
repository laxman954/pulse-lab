# The external partner API (a mock, Python standard library only; not part of "our" Java system).
FROM python:3.13-alpine
RUN apk add --no-cache iproute2 setpriv
COPY partner.py /srv/partner.py
