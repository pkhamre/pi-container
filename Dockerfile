# syntax=docker/dockerfile:1

FROM debian:13-slim@sha256:a29215f6a35e51e22adffa17f89e9d2ef06214e64a2bad10d765c46aea49f11f AS builder-tools

ARG HTTP_PROXY
ARG HTTPS_PROXY
ARG NO_PROXY
ARG http_proxy
ARG https_proxy
ARG no_proxy
ENV DEBIAN_FRONTEND=noninteractive
ENV NPM_CONFIG_CAFILE=/etc/ssl/certs/ca-certificates.crt

RUN export http_proxy="${http_proxy:-${HTTP_PROXY:-}}" https_proxy="${https_proxy:-${HTTPS_PROXY:-}}" no_proxy="${no_proxy:-${NO_PROXY:-}}"; \
    apt-get update && apt-get install --no-install-recommends -y \
      bash ca-certificates curl fd-find git gnupg jq kubernetes-client openssh-client openssl python3 ripgrep skopeo tar \
    && rm -rf /var/lib/apt/lists/*

COPY custom-ca.crt /tmp/custom-ca.crt
RUN cat /tmp/custom-ca.crt >> /etc/ssl/certs/ca-certificates.crt && rm /tmp/custom-ca.crt

ARG NODE_MAJOR=26
RUN export http_proxy="${http_proxy:-${HTTP_PROXY:-}}" https_proxy="${https_proxy:-${HTTPS_PROXY:-}}" no_proxy="${no_proxy:-${NO_PROXY:-}}"; \
    mkdir -p /etc/apt/keyrings && \
    curl -fsSL https://deb.nodesource.com/gpgkey/nodesource-repo.gpg.key -o /tmp/nodesource-repo.gpg.key && \
    test "$(gpg --show-keys --with-colons --fingerprint /tmp/nodesource-repo.gpg.key | awk -F: '$1 == "fpr" { print $10; exit }')" = "6F71F525282841EEDAF851B42F59B5F99B1BE0B4" && \
    gpg --dearmor -o /etc/apt/keyrings/nodesource.gpg /tmp/nodesource-repo.gpg.key && \
    rm -f /tmp/nodesource-repo.gpg.key && \
    echo "deb [signed-by=/etc/apt/keyrings/nodesource.gpg] https://deb.nodesource.com/node_${NODE_MAJOR}.x nodistro main" > /etc/apt/sources.list.d/nodesource.list && \
    apt-get update && apt-get install --no-install-recommends -y nodejs && \
    rm -rf /var/lib/apt/lists/*

ARG NPM_VERSION=latest
ARG PI_VERSION=1.10.0
RUN export http_proxy="${http_proxy:-${HTTP_PROXY:-}}" https_proxy="${https_proxy:-${HTTPS_PROXY:-}}" no_proxy="${no_proxy:-${NO_PROXY:-}}"; \
    npm install --global --no-audit --no-fund npm@"${NPM_VERSION}" \
      @earendil-works/pi-coding-agent@"${PI_VERSION}" \
    && PI_ROOT="$(npm root --global)" \
    && ln -sf "${PI_ROOT}/@earendil-works/pi-coding-agent/dist/bundle/cli.js" /usr/local/bin/pi \
    && chmod 0755 "${PI_ROOT}/@earendil-works/pi-coding-agent/dist/bundle/cli.js"

ARG HELM_VERSION=v4.3.1
RUN export http_proxy="${http_proxy:-${HTTP_PROXY:-}}" https_proxy="${https_proxy:-${HTTPS_PROXY:-}}" no_proxy="${no_proxy:-${NO_PROXY:-}}"; \
    arch="$(dpkg --print-architecture)"; case "${HELM_VERSION}/${arch}" in \
      v4.3.1/amd64) helm_arch=amd64; helm_sha256=0403a88ae20913d11b10a2467b50087721fea7581736da6b9d3992f5357fe54b;; \
      v4.3.1/arm64) helm_arch=arm64; helm_sha256=8cf8f66ecbc252ac8f7f06cca68aba88508ddfde3a6a34feb1678ad1694b4f88;; \
      *) echo "unsupported Helm version/architecture: ${HELM_VERSION}/${arch}; add a verified checksum first" >&2; exit 1;; esac; \
    curl -fsSL "https://get.helm.sh/helm-${HELM_VERSION}-linux-${helm_arch}.tar.gz" -o /tmp/helm.tar.gz && \
    printf '%s  %s\n' "$helm_sha256" /tmp/helm.tar.gz | sha256sum -c - && \
    tar -xzf /tmp/helm.tar.gz -C /tmp && install -m 0755 "/tmp/linux-${helm_arch}/helm" /usr/local/bin/helm && \
    rm -rf /tmp/helm.tar.gz "/tmp/linux-${helm_arch}"

RUN node --version && npm --version && pi --version && kubectl version --client && helm version --short && skopeo --version && ssh -V && bash --version | head -n 1

RUN ln -sf "$(command -v fdfind)" /usr/local/bin/fd

COPY scripts/collect-runtime-deps.sh /usr/local/bin/collect-runtime-deps.sh
RUN chmod 0755 /usr/local/bin/collect-runtime-deps.sh

FROM builder-tools AS collector

RUN mkdir -p /opt/runtime-rootfs && \
    /usr/local/bin/collect-runtime-deps.sh /opt/runtime-rootfs \
      pi node npm npx bash python3 git ssh rg fdfind kubectl helm skopeo \
      /usr/lib/git-core/git-remote-http /usr/lib/git-core/git-remote-https \
      mkdir mktemp find grep cat head tail sed awk ls cp mv rm chmod wc sort cut env date \
      dirname basename readlink pwd sh

RUN cd /opt/runtime-rootfs && \
    for dir in bin sbin lib lib64; do \
      if [ -d "${dir}" ] && [ ! -L "${dir}" ]; then \
        mkdir -p "usr/${dir}"; cp -a "${dir}"/. "usr/${dir}"/ 2>/dev/null || true; rm -rf "${dir}"; \
      fi; \
    done

ARG USER_UID=1000
ARG USER_GID=1000
RUN test "${USER_UID}" -gt 0 || { echo "USER_UID must be a positive, non-root UID" >&2; exit 1; }; \
    mkdir -p /opt/runtime-rootfs/app/.pi /opt/runtime-rootfs/app/.cache /opt/runtime-rootfs/app/.config/git /opt/runtime-rootfs/app/.ssh /opt/runtime-rootfs/workspace && \
    chown -R "${USER_UID}:${USER_GID}" /opt/runtime-rootfs/app /opt/runtime-rootfs/workspace && \
    printf 'pi:x:%s:%s:Pi User:/app:/bin/bash\n' "${USER_UID}" "${USER_GID}" >> /opt/runtime-rootfs/etc/passwd && \
    printf 'pi:x:%s:\n' "${USER_GID}" >> /opt/runtime-rootfs/etc/group

FROM gcr.io/distroless/base-debian13@sha256:389cad21f73e4c37b94ffe5b13736d5a92bd5bd3c6c6b38c2be1c881e14ba2bd AS final

WORKDIR /workspace

ENV HOME=/app
ENV PATH=/usr/local/bin:/usr/bin:/bin
ENV PI_CODING_AGENT_DIR=/app/.pi/agent
ENV NPM_CONFIG_CAFILE=/etc/ssl/certs/ca-certificates.crt
ENV NPM_CONFIG_CACHE=/tmp/.npm

COPY --from=collector /opt/runtime-rootfs/ /
COPY --chmod=0755 bootstrap.py /usr/local/bin/bootstrap.py

ARG USER_UID=1000
ARG USER_GID=1000
USER ${USER_UID}:${USER_GID}
ENTRYPOINT ["/usr/bin/python3", "/usr/local/bin/bootstrap.py"]
