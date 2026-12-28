FROM debian:bookworm-slim
RUN apt-get update && DEBIAN_FRONTEND=noninteractive apt-get install -y --no-install-recommends \
    openssh-server openssh-client bash-completion tmux tree rsync unzip zip file ripgrep fd-find \
    jq yq gawk less nano vim-tiny curl wget dnsutils iproute2 netcat-openbsd traceroute \
    htop procps lsof sysstat git python3 python3-pip python3-venv sqlite3 postgresql-client \
    mariadb-client openssl ca-certificates ffmpeg lnav \
 && rm -rf /var/lib/apt/lists/* /etc/ssh/ssh_host_* \
 && groupadd -g 20000 devops && useradd -u 20000 -g devops -m -s /bin/bash -p '*' devops \
 && mkdir -p /keys /diagnostics/logs /trust
COPY sshd_config /etc/ssh/sshd_config
COPY --chmod=755 start diag /usr/local/bin/
COPY AGENTS.md /home/devops/
EXPOSE 2222
ENTRYPOINT ["/usr/local/bin/start"]
