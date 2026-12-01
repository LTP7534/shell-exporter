FROM docker.m.daocloud.io/golang:1.23.3 AS builder
WORKDIR /root
COPY go.mod go.sum ./
RUN go env -w GOPROXY=https://goproxy.cn,direct && \
    go mod download
COPY . .
RUN CGO_ENABLED=0 GOOS=linux go build -o exporter main.go

FROM docker.m.daocloud.io/rockylinux:9
ENV LANG=en_US.UTF-8
RUN dnf -y install \
        ca-certificates \
        glibc-langpack-en \
        jq \
        telnet \
        python3 \
        python3-pip \
        python-unversioned-command && \
    dnf clean all && \
    rm -rf /var/cache/dnf && \
    mkdir -p /usr/share/app/shell && \
    python3 -m pip install --no-cache-dir \
        -i https://mirrors.aliyun.com/pypi/simple/ openpyxl
WORKDIR /usr/share/app
COPY --from=builder /root/exporter /usr/share/app/
CMD ["./exporter"]
