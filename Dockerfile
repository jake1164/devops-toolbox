# Dependabot updates the digest.
FROM debian:trixie-slim@sha256:faa19aad47c2bab02ff384beff2e98af8a452d6a089015a639b502e123d48979

# upgrade picks up fixes published since the pinned base image was built.
RUN apt-get update \
 && apt-get upgrade -y \
 && DEBIAN_FRONTEND=noninteractive apt-get install -y --no-install-recommends \
    openssh-server openssh-client ca-certificates openssl \
    bash-completion tmux less nano vim-tiny tree file \
    ripgrep fd-find jq yq gawk lnav git python3 \
    curl rsync zip unzip \
    dnsutils nftables iptables iproute2 netcat-openbsd traceroute \
    htop procps lsof sysstat \
    sqlite3 postgresql-client mariadb-client \
 && ln -s /usr/bin/fdfind /usr/local/bin/fd \
 && rm -rf /var/lib/apt/lists/* /var/cache/apt/* /var/log/apt /var/log/dpkg.log /etc/ssh/ssh_host_* \
 && find / -xdev -type f -perm /6000 -exec chmod a-s {} + \
 && groupadd -g 20000 devops && useradd -u 20000 -g devops -m -s /bin/bash -p '*' devops \
 && mkdir -p /keys /diagnostics /trust /usr/local/share/devops-toolbox \
 # Debian's bash reads this file for SSH commands as well as interactive shells, so
 # every shell session gets the limit. SFTP does not start a shell.
 && sed -i '1i [ -r /run/toolbox-user-procs ] && read -r n < /run/toolbox-user-procs && ulimit -u "$n" 2>/dev/null; unset n' /etc/bash.bashrc

COPY --chown=root:root --chmod=644 sshd_config /etc/ssh/sshd_config
COPY --chown=root:root --chmod=755 start diag healthcheck /usr/local/bin/
COPY --chown=root:root --chmod=644 docs/runtime-agent.md isolate.py pam-sync.py /usr/local/share/devops-toolbox/

# Fail the build rather than ship an entrypoint broken by CRLF.
RUN ! grep -l "$(printf '\r')" /usr/local/bin/start /usr/local/bin/diag /usr/local/bin/healthcheck /etc/ssh/sshd_config \
 && ln -s /usr/local/share/devops-toolbox/runtime-agent.md /home/devops/AGENTS.md

EXPOSE 2222
# No --start-interval: it needs Engine 25 to build. Older engines run the first
# probe after one full interval, so the interval is also the time to "healthy".
HEALTHCHECK --interval=30s --timeout=10s --start-period=15s CMD ["/usr/local/bin/healthcheck"]
ENTRYPOINT ["/usr/local/bin/start"]

# Last, so that metadata changes do not invalidate the package layer.
ARG VERSION=dev
ARG REVISION=unknown
ARG CREATED=unknown
LABEL org.opencontainers.image.title="DevOps Toolbox" \
      org.opencontainers.image.description="Certificate-only SSH workspace for reading supplied diagnostic snapshots and logs" \
      org.opencontainers.image.source="https://github.com/jake1164/devops-toolbox" \
      org.opencontainers.image.licenses="MIT" \
      org.opencontainers.image.version="$VERSION" \
      org.opencontainers.image.revision="$REVISION" \
      org.opencontainers.image.created="$CREATED"
