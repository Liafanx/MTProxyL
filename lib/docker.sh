#!/bin/bash
# MTProxyL — Docker: сборка, запуск, управление контейнером

install_docker() {
    if command -v docker &>/dev/null; then
        log_success "Docker уже установлен"
        return 0
    fi

    log_info "Установка Docker..."
    _wait_apt
    local os; os=$(detect_os)
    case "$os" in
        debian) curl -fsSL https://get.docker.com | sh ;;
        rhel)
            local _repo="https://download.docker.com/linux/centos/docker-ce.repo"
            [ -f /etc/os-release ] && . /etc/os-release
            [ "$ID" = "fedora" ] && _repo="https://download.docker.com/linux/fedora/docker-ce.repo"
            if command -v dnf &>/dev/null; then
                # config-manager живёт в dnf-plugins-core: на минимальных
                # образах RHEL/AlmaLinux/Rocky его нет, и подключение репо
                # молча проваливалось. Последний рубеж — скачать .repo сами.
                dnf install -y dnf-plugins-core &>/dev/null || true
                dnf config-manager --add-repo "$_repo" &>/dev/null \
                    || dnf config-manager addrepo --from-repofile="$_repo" &>/dev/null \
                    || curl -fsSL "$_repo" -o /etc/yum.repos.d/docker-ce.repo \
                    || { log_error "Не удалось подключить репозиторий Docker"; return 1; }
                # --allowerasing: на RHEL9-производных containerd.io конфликтует
                # с runc из подсистемы podman
                dnf install -y docker-ce docker-ce-cli containerd.io \
                    || dnf install -y --allowerasing docker-ce docker-ce-cli containerd.io
            else
                yum install -y yum-utils
                yum-config-manager --add-repo "$_repo" \
                    || curl -fsSL "$_repo" -o /etc/yum.repos.d/docker-ce.repo \
                    || { log_error "Не удалось подключить репозиторий Docker"; return 1; }
                yum install -y docker-ce docker-ce-cli containerd.io
            fi ;;
        alpine) apk add --no-cache docker docker-compose ;;
        *) log_error "ОС не поддерживается. Установите Docker вручную."; return 1 ;;
    esac

    systemctl enable docker 2>/dev/null || true
    systemctl start docker 2>/dev/null || true
    command -v docker &>/dev/null && log_success "Docker установлен" || { log_error "Установка Docker не удалась"; return 1; }
}

wait_for_docker() {
    local retries=10
    while [ $retries -gt 0 ]; do
        docker info &>/dev/null && return 0
        sleep 1; retries=$((retries - 1))
    done
    log_error "Docker не отвечает"
    return 1
}

# Образ из готового бинарника: скачиваем ассет релиза с проверкой sha256 и
# кладём в scratch. Бинарник musl статический, шелла и пакетного менеджера в
# образе нет; root оставляем — движку нужен 443 и запись состояния.
_build_telemt_image_from_release() {
    local _version="$1"
    local _tag="${TELEMT_MIN_VERSION}"
    local _arch
    case "$(uname -m)" in
        x86_64|amd64)  _arch="x86_64" ;;
        aarch64|arm64) _arch="aarch64" ;;
        *) return 1 ;;
    esac
    local _asset="telemt-${_arch}-linux-musl.tar.gz"
    local _base="https://github.com/${TELEMT_GITHUB}/releases/download/${_tag}"

    local _dir; _dir=$(mktemp -d "${TMPDIR:-/tmp}/mtproxyl-relimg.XXXXXX") || return 1
    log_info "Скачивание бинарника telemt ${_tag} (${_arch})..."
    if ! curl -fsSL --retry 3 --max-time 120 "${_base}/${_asset}" -o "${_dir}/${_asset}"; then
        rm -rf "$_dir"; return 1
    fi
    if curl -fsSL --retry 3 --max-time 30 "${_base}/${_asset}.sha256" -o "${_dir}/${_asset}.sha256"; then
        if ! (cd "$_dir" && sha256sum -c "${_asset}.sha256" >/dev/null 2>&1); then
            log_warn "Контрольная сумма бинарника не сошлась — берём другой путь"
            rm -rf "$_dir"; return 1
        fi
    else
        log_warn "Файл контрольной суммы не скачался — проверить нечем"
        rm -rf "$_dir"; return 1
    fi
    if ! tar -xzf "${_dir}/${_asset}" -C "$_dir" 2>/dev/null || [ ! -f "${_dir}/telemt" ]; then
        rm -rf "$_dir"; return 1
    fi
    # scratch не даст ни линковщика, ни libc: динамический бинарник там молча
    # не запустится, поэтому проверяем до сборки.
    if command -v readelf >/dev/null 2>&1 && \
       readelf -lW "${_dir}/telemt" 2>/dev/null | grep -q "Requesting program interpreter"; then
        log_warn "Бинарник релиза динамический — образ из него не собрать"
        rm -rf "$_dir"; return 1
    fi
    chmod 755 "${_dir}/telemt"

    # Корневые сертификаты нужны движку для getProxyConfig по HTTPS.
    local _ca=""
    for _ca in /etc/ssl/certs/ca-certificates.crt /etc/pki/tls/certs/ca-bundle.crt; do
        [ -f "$_ca" ] && break || _ca=""
    done
    [ -n "$_ca" ] || { log_warn "Не найден набор корневых сертификатов"; rm -rf "$_dir"; return 1; }
    cp "$_ca" "${_dir}/ca-certificates.crt"

    cat > "${_dir}/Dockerfile" << 'DOCKERFILE_EOF'
FROM scratch
COPY ca-certificates.crt /etc/ssl/certs/ca-certificates.crt
COPY telemt /usr/local/bin/telemt
STOPSIGNAL SIGINT
ENTRYPOINT ["/usr/local/bin/telemt"]
DOCKERFILE_EOF

    local _platform=""
    case "$(uname -m)" in
        x86_64|amd64)  _platform="linux/amd64" ;;
        aarch64|arm64) _platform="linux/arm64" ;;
    esac
    local _cmd=(docker build -t "${DOCKER_IMAGE_BASE}:${_version}")
    [ -n "$_platform" ] && _cmd+=(--platform "$_platform")
    _cmd+=("$_dir")

    if "${_cmd[@]}" >/dev/null 2>&1; then
        rm -rf "$_dir"; return 0
    fi
    rm -rf "$_dir"; return 1
}

build_telemt_image() {
    local force="${1:-false}"
    local commit="${TELEMT_COMMIT}"
    local version="${TELEMT_MIN_VERSION}-${commit}"

    # Без force версию не меняем: выбранный пользователем образ уже на месте,
    # иначе WEB/Selfmask при переприменении откатывали движок на закреплённый.
    if [ "$force" = "false" ]; then
        local _selected; _selected=$(cat "${INSTALL_DIR}/.telemt_version" 2>/dev/null)
        if [ -n "$_selected" ] && docker image inspect "${DOCKER_IMAGE_BASE}:${_selected}" &>/dev/null; then
            return 0
        fi
    fi

    if [ "$force" = "false" ] && docker image inspect "${DOCKER_IMAGE_BASE}:${version}" &>/dev/null; then
        echo "$version" > "${INSTALL_DIR}/.telemt_version"
        return 0
    fi

    # Стратегия 1: Pull из реестра
    log_info "Загрузка telemt v${version}..."
    if [ "$force" != source ] && docker pull "${REGISTRY_IMAGE}:${version}" 2>/dev/null; then
        docker tag "${REGISTRY_IMAGE}:${version}" "${DOCKER_IMAGE_BASE}:${version}"
        docker tag "${DOCKER_IMAGE_BASE}:${version}" "${DOCKER_IMAGE_BASE}:latest" 2>/dev/null || true
        log_success "Загружен telemt v${version}"
        echo "$version" > "${INSTALL_DIR}/.telemt_version"
        return 0
    fi

    # Стратегия 2: официальный бинарник нужного релиза, без компиляции.
    if [ "$force" != "source" ] && _build_telemt_image_from_release "$version"; then
        docker tag "${DOCKER_IMAGE_BASE}:${version}" "${DOCKER_IMAGE_BASE}:latest" 2>/dev/null || true
        log_success "Собран telemt v${version} из релизного бинарника"
        echo "$version" > "${INSTALL_DIR}/.telemt_version"
        return 0
    fi

    # Стратегия 3: Pull latest — только без явного выбора версии.
    if [ "$force" != "source" ] && [ "$force" != "true" ]; then
        log_info "Точная версия не найдена, пробуем latest..."
        if docker pull "${REGISTRY_IMAGE}:latest" 2>/dev/null; then
            local _latest_version="" _latest_output
            if _latest_output=$(docker run --rm --network none --read-only --cap-drop ALL "${REGISTRY_IMAGE}:latest" --version 2>/dev/null); then
                _latest_version=$(awk 'END {print $NF}' <<< "$_latest_output")
            fi
            if [ "${_latest_version#v}" = "${TELEMT_MIN_VERSION#v}" ]; then
                docker tag "${REGISTRY_IMAGE}:latest" "${DOCKER_IMAGE_BASE}:${version}"
                docker tag "${DOCKER_IMAGE_BASE}:${version}" "${DOCKER_IMAGE_BASE}:latest" 2>/dev/null || true
                log_success "Загружен telemt ${_latest_version} (latest)"
                echo "$version" > "${INSTALL_DIR}/.telemt_version"
                return 0
            fi
            log_warn "latest не подтверждает требуемую версию ${TELEMT_MIN_VERSION} — пробуем исходники"
        fi
    fi

    # Стратегия 4: Сборка из исходников
    log_warn "Образ недоступен, компиляция из исходников..."
    local build_dir
    build_dir=$(mktemp -d "${TMPDIR:-/tmp}/mtproxyl-build.XXXXXX")

    cat > "${build_dir}/Dockerfile" << 'DOCKERFILE_EOF'
FROM rust:1-bookworm AS builder
ARG TELEMT_COMMIT
RUN apt-get update && apt-get install -y --no-install-recommends git && rm -rf /var/lib/apt/lists/*
RUN git clone "https://github.com/telemt/telemt.git" /build
WORKDIR /build
RUN git checkout "${TELEMT_COMMIT}"
ENV CARGO_BUILD_JOBS=1 CARGO_PROFILE_RELEASE_LTO=off CARGO_PROFILE_RELEASE_CODEGEN_UNITS=16 CARGO_PROFILE_RELEASE_DEBUG=0
RUN cargo build --release --locked -j 1 && (strip target/release/telemt 2>/dev/null || true) && cp target/release/telemt /telemt

FROM debian:bookworm-slim
RUN apt-get update && apt-get install -y --no-install-recommends ca-certificates && rm -rf /var/lib/apt/lists/*
COPY --from=builder /telemt /usr/local/bin/telemt
RUN chmod +x /usr/local/bin/telemt
STOPSIGNAL SIGINT
ENTRYPOINT ["telemt"]
DOCKERFILE_EOF

    log_info "Компиляция: одна задача Cargo, без LTO и отладочных символов"
    log_info "Свободно RAM: $(awk '/MemAvailable:/ {printf "%.0f MiB", $2/1024}' /proc/meminfo), swap: $(awk '/SwapFree:/ {printf "%.0f MiB", $2/1024}' /proc/meminfo)"
    local _platform=""
    case "$(uname -m)" in
        x86_64|amd64) _platform="linux/amd64" ;;
        aarch64|arm64) _platform="linux/arm64" ;;
    esac

    local _build_cmd=(docker build --build-arg "TELEMT_COMMIT=${commit}" -t "${DOCKER_IMAGE_BASE}:${version}")
    [ -n "$_platform" ] && _build_cmd+=(--platform "$_platform")
    _build_cmd+=("$build_dir")

    if "${_build_cmd[@]}"; then
        docker tag "${DOCKER_IMAGE_BASE}:${version}" "${DOCKER_IMAGE_BASE}:latest" 2>/dev/null || true
        log_success "Собран telemt v${version}"
        echo "$version" > "${INSTALL_DIR}/.telemt_version"
    else
        log_error "Сборка не удалась — причина в выводе Docker/Cargo выше"
        log_info "При SIGKILL/137 проверьте OOM в журнале ядра, свободную RAM, swap и лимит памяти контейнера"
        log_info "Гарантированного минимума 2 ГБ нет. Можно использовать готовый образ или бинарный движок"
        rm -rf "$build_dir"
        return 1
    fi
    rm -rf "$build_dir"
}

# Старые установки не записывали .telemt_version. Перед удалением контейнера
# запоминаем его фактический управляемый образ, чтобы обычный restart из
# Selfmask/WEB/настроек не превратился в неявное обновление движка.
remember_proxy_container_version() {
    { engine_is_binary || mtdd_mgr_active; } && return 0
    [ -s "${INSTALL_DIR}/.telemt_version" ] && return 0
    local _image _version
    _image=$(docker inspect -f '{{.Config.Image}}' "$CONTAINER_NAME" 2>/dev/null) || return 0
    case "$_image" in
        "${DOCKER_IMAGE_BASE}:"*|"${REGISTRY_IMAGE}:"*) ;;
        *) return 0 ;;
    esac
    _version="${_image##*:}"
    [[ "$_version" =~ ^[0-9]+\.[0-9]+ ]] || return 0
    docker image inspect "$_image" &>/dev/null || return 0
    mkdir -p "$INSTALL_DIR"
    printf '%s\n' "$_version" > "${INSTALL_DIR}/.telemt_version"
    chmod 600 "${INSTALL_DIR}/.telemt_version"
}

get_telemt_version() {
    mtdd_mgr_active && { mtdd_mgr_version; return; }
    engine_is_binary && { binengine_version; return; }
    local ver
    ver=$(cat "${INSTALL_DIR}/.telemt_version" 2>/dev/null)
    [ -n "$ver" ] && { echo "$ver"; return; }
    ver=$(docker images --format '{{.Tag}}' "${DOCKER_IMAGE_BASE}" 2>/dev/null | grep -E '^[0-9]+\.' | head -1)
    [ -n "$ver" ] && { echo "$ver"; return; }
    echo "unknown"
}

get_docker_image() {
    local ver; ver=$(get_telemt_version)
    [ "$ver" = "unknown" ] && echo "${DOCKER_IMAGE_BASE}:latest" || echo "${DOCKER_IMAGE_BASE}:${ver}"
}

# Команды только на просмотр (_RUNNING_CACHE_OK=1) спрашивают состояние
# один раз: каждый docker inspect — десятки миллисекунд, а status звал его
# шесть раз. Запуск и остановка кэш не включают.
is_proxy_running() {
    [ "${_RUNNING_CACHE_OK:-}" = 1 ] || { _is_proxy_running_raw; return; }
    if [ -z "${_RUNNING_CACHE:-}" ]; then
        _is_proxy_running_raw
        _RUNNING_CACHE=$?
    fi
    return "$_RUNNING_CACHE"
}

_is_proxy_running_raw() {
    if [ "${MTPROXYL_MODE:-manager}" != "manager" ]; then
        case "${DETECTED_MODE:-unknown}" in
            docker|mtproxymax)
                [ -n "$DETECTED_CONTAINER" ] || return 1
                # docker ps показывает и контейнер в состоянии Restarting —
                # падающая в цикле цель выглядела бы как «РАБОТАЕТ»
                local _tst
                _tst=$(docker inspect -f '{{.State.Running}}|{{.State.Restarting}}' "$DETECTED_CONTAINER" 2>/dev/null) || return 1
                [ "$_tst" = "true|false" ] ;;
            local|config_only|manual)
                # Есть юнит — он и есть источник правды: после `systemctl stop`
                # цель остановлена, даже если на хосте виден процесс telemt из
                # контейнера (в хостовом PID namespace они тоже видны).
                if _telemt_unit_exists; then
                    systemctl is-active --quiet telemt.service 2>/dev/null && return 0
                    # Юнит неактивен — работающей цель считаем, только если
                    # telemt подняли мимо systemd, прямо на хосте.
                    _telemt_host_pids >/dev/null
                    return
                fi
                _telemt_host_pids >/dev/null ;;
            mtdd) mtdd_running ;;
            *) return 1 ;;
        esac
        return
    fi
    mtdd_mgr_active && { mtdd_mgr_running; return; }
    engine_is_binary && { binengine_running; return; }
    # docker ps показывает и контейнер в состоянии Restarting, поэтому
    # падающий в цикле контейнер выглядел как «РАБОТАЕТ». Смотрим состояние.
    local _st
    _st=$(docker inspect -f '{{.State.Running}}|{{.State.Restarting}}' "$CONTAINER_NAME" 2>/dev/null) || return 1
    [ "$_st" = "true|false" ]
}

# Состояние собственного контейнера: running|restarting|exited|created|absent
own_container_state() {
    mtdd_mgr_active && { mtdd_mgr_state; return; }
    engine_is_binary && { binengine_state; return; }
    command -v docker &>/dev/null || { echo "absent"; return; }
    local _running _restarting _status
    _status=$(docker inspect -f '{{.State.Status}}|{{.State.Running}}|{{.State.Restarting}}' "$CONTAINER_NAME" 2>/dev/null) || { echo "absent"; return; }
    IFS='|' read -r _status _running _restarting <<< "$_status"
    if [ "$_restarting" = "true" ]; then echo "restarting"; return; fi
    if [ "$_running" = "true" ]; then echo "running"; return; fi
    echo "${_status:-absent}"
}

# Короткая причина, почему свой контейнер не работает — только когда это
# действительно проблема. Чистая остановка (exited с кодом 0) — обычное
# состояние после «Остановить», её не показываем и логами не пугаем.
own_container_problem() {
    mtdd_mgr_active && { mtdd_mgr_problem; return; }
    engine_is_binary && { binengine_problem; return; }
    local _st; _st=$(own_container_state)
    case "$_st" in
        running|absent|created) return 1 ;;
    esac

    local _code
    _code=$(docker inspect -f '{{.State.ExitCode}}' "$CONTAINER_NAME" 2>/dev/null)
    [ "$_st" = "exited" ] && [ "${_code:-0}" = "0" ] && return 1

    # Берём последнюю строку, похожую на ошибку; если таких нет — просто
    # последнюю. Timestamp отрезаем, он в панели только мешает.
    local _log _err
    _log=$(docker logs --tail 20 "$CONTAINER_NAME" 2>&1 | tr -d '\r')
    _err=$(grep -iE 'error|panic|fatal|denied|refused|in use|failed' <<< "$_log" | tail -1)
    [ -z "$_err" ] && _err=$(tail -1 <<< "$_log")
    _err=$(sed -E 's/^[0-9]{4}-[0-9]{2}-[0-9]{2}T[0-9:.]+Z?[[:space:]]*//' <<< "$_err" | cut -c1-100)

    echo "${_st} (exit=${_code:-?})${_err:+: ${_err}}"
}

get_proxy_uptime() {
    is_proxy_running || { echo "0"; return; }
    if [ "${MTPROXYL_MODE:-manager}" != "manager" ]; then
        case "${DETECTED_MODE:-unknown}" in
            docker|mtproxymax)
                local started_at
                started_at=$(docker inspect --format '{{.State.StartedAt}}' "$DETECTED_CONTAINER" 2>/dev/null)
                [ -z "$started_at" ] && { echo "0"; return; }
                local start_epoch now_epoch
                start_epoch=$(_iso_to_epoch "$started_at")
                now_epoch=$(date +%s)
                [ "$start_epoch" -gt 0 ] 2>/dev/null && echo $((now_epoch - start_epoch)) || echo "0" ;;
            local|config_only|manual)
                # ActiveEnterTimestamp остаётся и после остановки службы,
                # поэтому берём его только у активного юнита; процесс,
                # запущенный мимо systemd, считаем по времени жизни.
                local since_epoch now_epoch _pid
                if _telemt_unit_exists && systemctl is-active --quiet telemt.service 2>/dev/null; then
                    since_epoch=$(systemctl show telemt.service -p ActiveEnterTimestamp --value 2>/dev/null | xargs -I{} date -d {} +%s 2>/dev/null)
                    now_epoch=$(date +%s)
                    [ -n "$since_epoch" ] && [ "$since_epoch" -gt 0 ] 2>/dev/null && echo $((now_epoch - since_epoch)) || echo "0"
                    return
                fi
                local _et=""
                _pid=$(_telemt_host_pids | head -1)
                [ -n "$_pid" ] && _et=$(ps -o etimes= -p "$_pid" 2>/dev/null | tr -cd '0-9')
                echo "${_et:-0}" ;;
            mtdd) mtdd_uptime_seconds ;;
            *) echo "0" ;;
        esac
        return
    fi
    mtdd_mgr_active && { mtdd_mgr_uptime; return; }
    engine_is_binary && { binengine_uptime; return; }
    local started_at
    started_at=$(docker inspect --format '{{.State.StartedAt}}' "$CONTAINER_NAME" 2>/dev/null)
    [ -z "$started_at" ] && { echo "0"; return; }
    local start_epoch now_epoch
    start_epoch=$(_iso_to_epoch "$started_at")
    now_epoch=$(date +%s)
    [ "$start_epoch" -gt 0 ] 2>/dev/null && echo $((now_epoch - start_epoch)) || echo "0"
}

# ── Абстракция цели: работает и на своём контейнере, и на чужой цели ──
# _telemt_unit_exists() определён в lib/detect.sh — им же пользуется
# detect_telemt(), чтобы остановленная служба определялась как local.

restart_target() {
    if [ "${MTPROXYL_MODE:-manager}" != "manager" ]; then
        web_target_heal_tables || true
        case "${DETECTED_MODE:-unknown}" in
            docker)
                log_info "Перезапуск контейнера ${DETECTED_CONTAINER}..."
                docker restart "$DETECTED_CONTAINER" &>/dev/null \
                    && log_success "Контейнер перезапущен" \
                    || log_warn "Не удалось перезапустить контейнер" ;;
            mtproxymax)
                command -v mtproxymax &>/dev/null && mtproxymax restart &>/dev/null \
                    && log_success "mtproxymax перезапущен" \
                    || log_warn "Не удалось перезапустить mtproxymax" ;;
            local|config_only|manual)
                if _telemt_unit_exists; then
                    log_info "Перезапуск telemt.service..."
                    systemctl restart telemt.service &>/dev/null \
                        && log_success "telemt.service перезапущен" \
                        || log_warn "Не удалось перезапустить telemt.service"
                elif _telemt_host_pids >/dev/null; then
                    # shellcheck disable=SC2046
                    kill -HUP $(_telemt_host_pids) 2>/dev/null \
                        && log_success "Процессу telemt отправлен SIGHUP" \
                        || log_warn "Не удалось отправить сигнал telemt"
                else
                    log_warn "telemt не запущен и systemd-юнит не найден — запустите цель вручную"
                fi ;;
            mtdd) mtdd_restart ;;
            *) log_warn "Нет способа перезапустить обнаруженную цель (${DETECTED_MODE:-unknown})" ;;
        esac
        return
    fi
    restart_proxy_container
}

start_target() {
    if [ "${MTPROXYL_MODE:-manager}" != "manager" ]; then
        if is_proxy_running; then
            log_info "Цель уже запущена"
            return 0
        fi
        case "${DETECTED_MODE:-unknown}" in
            docker)
                [ -n "$DETECTED_CONTAINER" ] || { log_warn "Контейнер цели не определён"; return 1; }
                log_info "Запуск контейнера ${DETECTED_CONTAINER}..."
                docker start "$DETECTED_CONTAINER" &>/dev/null \
                    && log_success "Контейнер запущен" \
                    || log_warn "Не удалось запустить контейнер" ;;
            mtproxymax)
                command -v mtproxymax &>/dev/null && mtproxymax start &>/dev/null \
                    && log_success "mtproxymax запущен" \
                    || log_warn "Не удалось запустить mtproxymax" ;;
            local|config_only|manual)
                if _telemt_unit_exists; then
                    log_info "Запуск telemt.service..."
                    systemctl start telemt.service &>/dev/null \
                        && log_success "telemt.service запущен" \
                        || { log_warn "Не удалось запустить telemt.service"
                             journalctl -u telemt.service -n 10 --no-pager 2>/dev/null | sed 's/^/    /'; }
                else
                    log_warn "systemd-юнит telemt.service не найден — запустите цель вручную"
                fi ;;
            mtdd) mtdd_start ;;
            *) log_warn "Нет способа запустить обнаруженную цель (${DETECTED_MODE:-unknown})" ;;
        esac
        return
    fi
    start_proxy_container
}

stop_target() {
    if [ "${MTPROXYL_MODE:-manager}" != "manager" ]; then
        case "${DETECTED_MODE:-unknown}" in
            docker)
                log_info "Остановка контейнера ${DETECTED_CONTAINER}..."
                docker stop "$DETECTED_CONTAINER" &>/dev/null && log_success "Контейнер остановлен" || log_warn "Не удалось остановить контейнер" ;;
            mtproxymax)
                command -v mtproxymax &>/dev/null && mtproxymax stop &>/dev/null && log_success "mtproxymax остановлен" || log_warn "Не удалось остановить mtproxymax" ;;
            local|config_only|manual)
                if _telemt_unit_exists; then
                    systemctl stop telemt.service &>/dev/null && log_success "telemt.service остановлен" || log_warn "Не удалось остановить telemt.service"
                    # Служба остановлена, а процесс на хосте всё ещё жив: его
                    # запускали мимо systemd либо он не завершился. Без этого
                    # предупреждения цель осталась бы «работающей» без причины.
                    if _telemt_host_pids >/dev/null; then
                        log_warn "На хосте остался процесс telemt (PID: $(_telemt_host_pids | tr '\n' ' ')) — запущен не через systemd"
                    fi
                elif _telemt_host_pids >/dev/null; then
                    # shellcheck disable=SC2046
                    kill $(_telemt_host_pids) 2>/dev/null \
                        && log_success "Процесс telemt остановлен" \
                        || log_warn "Не удалось остановить процесс telemt"
                else
                    log_warn "Процесс telemt на хосте не найден"
                fi ;;
            mtdd) mtdd_stop ;;
            *) log_warn "Нет способа остановить обнаруженную цель (${DETECTED_MODE:-unknown})" ;;
        esac
        return
    fi
    stop_proxy_container
}

# Ctrl+C во время просмотра логов должен возвращать в меню, а не убивать
# скрипт: journalctl -f / docker logs -f получают SIGINT из того же
# терминала, поэтому на время стрима ставим свой обработчик INT.
show_target_logs() {
    local _tail="${1:-30}"
    local _rc=0
    trap ':' INT
    _show_target_logs_stream "$_tail" || _rc=$?
    trap - INT
    echo ""
    return $_rc
}

_show_target_logs_stream() {
    local _tail="${1:-30}"
    if [ "${MTPROXYL_MODE:-manager}" != "manager" ]; then
        case "${DETECTED_MODE:-unknown}" in
            docker|mtproxymax) docker logs -f --tail "$_tail" "$DETECTED_CONTAINER" 2>&1 ;;
            local|config_only|manual)
                if _telemt_unit_exists; then
                    journalctl -u telemt.service -f -n "$_tail"
                else
                    log_warn "Логи недоступны: процесс telemt не привязан к systemd-юниту"
                fi ;;
            mtdd) mtdd_logs "$_tail" ;;
            *) log_warn "Логи недоступны для обнаруженной цели (${DETECTED_MODE:-unknown})" ;;
        esac
        return
    fi
    mtdd_mgr_active && { journalctl -u "$MTDD_MGR_SERVICE" -f -n "$_tail"; return; }
    engine_is_binary && { journalctl -u "$ENGINE_SERVICE" -f -n "$_tail"; return; }
    docker logs -f --tail "$_tail" "$CONTAINER_NAME" 2>&1
}

reload_target_config() {
    if [ "${MTPROXYL_MODE:-manager}" != "manager" ]; then
        case "${DETECTED_MODE:-unknown}" in
            docker)     docker kill -s SIGHUP "$DETECTED_CONTAINER" 2>/dev/null || restart_target ;;
            local|config_only|manual)
                # shellcheck disable=SC2046
                if _telemt_unit_exists && systemctl is-active --quiet telemt.service 2>/dev/null; then
                    systemctl kill -s HUP telemt.service 2>/dev/null || restart_target
                elif _telemt_host_pids >/dev/null; then
                    kill -HUP $(_telemt_host_pids) 2>/dev/null || restart_target
                else
                    restart_target
                fi ;;
            # SIGHUP mtdd перечитывает только me_* и media_*: всё остальное — рестарт.
            mtdd)       mtdd_restart ;;
            *)          restart_target ;;
        esac
        return
    fi
    reload_proxy_config
}

run_proxy_container() {
    if mtdd_mgr_active; then
        mtdd_mgr_ensure_installed || { log_error "Не удалось поставить mtdd"; return 1; }
    elif engine_is_binary; then
        binengine_ensure_installed || { log_error "Не удалось поставить бинарник движка"; return 1; }
    else
        local _selected_image; _selected_image=$(get_docker_image)
        if [ "$_selected_image" = "${DOCKER_IMAGE_BASE}:latest" ] \
           || ! docker image inspect "$_selected_image" &>/dev/null; then
            build_telemt_image || { log_error "Не удалось собрать образ"; return 1; }
        fi
    fi

    # Пустой массив ещё не значит пустую базу: команда могла не звать
    # load_secrets, а созданный здесь 'default' затрёт файл всеми своими
    # пользователями. Перечитываем с диска, прежде чем что-то создавать.
    [ ${#SECRETS_LABELS[@]} -eq 0 ] && { load_secrets 2>/dev/null || true; }
    if [ ${#SECRETS_LABELS[@]} -eq 0 ]; then
        log_info "Нет секретов, создаём default..."
        secret_add "default" "" "true"
    fi

    # Проверяем metrics port — если занят, выбираем свободный
    if ! is_port_available "${PROXY_METRICS_PORT:-9090}"; then
        local _current_metrics="${PROXY_METRICS_PORT:-9090}"
        local _new_metrics
        _new_metrics=$(find_free_metrics_port 9090 9199) || _new_metrics=""
        if [ -n "$_new_metrics" ] && [ "$_new_metrics" != "$_current_metrics" ]; then
            log_warn "Порт метрик ${_current_metrics} занят — переключаемся на ${_new_metrics}"
            PROXY_METRICS_PORT="$_new_metrics"
            save_settings
        elif [ -z "$_new_metrics" ]; then
            log_error "Не удалось найти свободный порт для метрик в диапазоне 9090..9199"
            return 1
        fi
    fi

    # Generate config (один вызов с обработкой ошибки)
    generate_telemt_config || { log_error "Ошибка генерации конфига"; return 1; }

    if mtdd_mgr_active; then
        mtdd_mgr_launch || return 1
    elif engine_is_binary; then
        binengine_launch || return 1
    else
        docker rm -f "$CONTAINER_NAME" 2>/dev/null || true

        log_info "Запуск движка: $(proxy_transport_mode_title 2>/dev/null || echo MTProto)..."
        local _args=(
            --name "$CONTAINER_NAME"
            --restart unless-stopped
            --network host
            --log-opt max-size=10m --log-opt max-file=3
        )
        [ -n "${PROXY_CPUS}" ] && _args+=(--cpus "${PROXY_CPUS}")
        [ -n "${PROXY_MEMORY}" ] && _args+=(--memory "${PROXY_MEMORY}" --memory-swap "${PROXY_MEMORY}")

        # Движок заменяет checkpoint через rename, поэтому нужен весь каталог.
        [ ! -d "${INSTALL_DIR}/quota-state" ] || _args+=(-v "${INSTALL_DIR}/quota-state:${INSTALL_DIR}/quota-state")

        # Сайт-заглушку WEB движок читает с диска, а у контейнера своя ФС —
        # без проброса он не стартует вовсе.
        if web_is_enabled 2>/dev/null && [ "${WEB_DECOY_MODE:-empty}" != "http_upstream" ]; then
            local _decoy; _decoy=$(web_effective_decoy_dir 2>/dev/null)
            [ -d "$_decoy" ] && _args+=(-v "${_decoy}:${_decoy}:ro")
        fi

        local _run_err=""
        _run_err=$(docker run -d "${_args[@]}" \
            --ulimit nofile=65535:65535 \
            -v "${CONFIG_DIR}/config.toml:/etc/telemt.toml:ro" \
            "$(get_docker_image)" /etc/telemt.toml 2>&1) || {
                log_error "Не удалось запустить контейнер"
                echo "$_run_err" | sed 's/^/    /' >&2
                return 1
            }
    fi

    sleep 2
    if is_proxy_running; then
        log_success "Прокси запущен: $(proxy_transport_mode_title 2>/dev/null || echo MTProto)"

        # Внутри многошаговой операции ссылки здесь преждевременны: публичный
        # порт ещё не настроен, и печатать нерабочие сейчас незачем — итог
        # покажет сама операция, когда закончит.
        [ "${MTPROXYL_QUIET_LINKS:-false}" = "true" ] && return 0

        local server_ip; server_ip=$(get_public_ip)
        [ -n "$server_ip" ] && {
            echo ""
            # Ссылки у всех одинаковы с точностью до секрета: виды и домены
            # считаем один раз — по разу на пользователя это были минуты.
            local i _kind _fs _dom _tpl="" _wd="" _wb="" _wm="${WEB_SECRET_MODE:-dd}" _out="" _l
            if mtproto_is_enabled 2>/dev/null; then
                while IFS='|' read -r _kind _fs _dom; do
                    [ -n "$_fs" ] || continue
                    _tpl+="${DIM}($(link_kind_title "$_kind" "$_dom")):${NC} ${CYAN}tg://proxy?server=${server_ip}&port=${PROXY_PORT}&secret=${_fs}${NC}"$'\n'
                done <<< "$(build_link_secrets "@RAW@")"
            fi
            if web_is_enabled 2>/dev/null; then
                _wd=$(web_domain 2>/dev/null) || _wd=""
                _wb=$(web_base_path 2>/dev/null)
            fi
            for i in "${!SECRETS_LABELS[@]}"; do
                [ "${SECRETS_ENABLED[$i]}" = "true" ] || continue
                while IFS= read -r _l; do
                    [ -n "$_l" ] && _out+="  ${BOLD}${SECRETS_LABELS[$i]}${NC} ${_l}"$'\n'
                done <<< "${_tpl//@RAW@/${SECRETS_KEYS[$i]}}"
                [ -n "$_wd" ] && _web_format_link_fast "$_wd" "$_wb" "$_wm" "${SECRETS_KEYS[$i]}" \
                    && _out+="  ${BOLD}${SECRETS_LABELS[$i]}${NC} ${DIM}(WEB):${NC} ${CYAN}${_WEB_LINK_OUT}${NC}"$'\n'
            done
            printf '%b' "$_out"
            echo ""
        }
        return 0
    elif mtdd_mgr_active; then
        log_error "mtdd не запустился — проверьте логи: journalctl -u ${MTDD_MGR_SERVICE} -n 50"
        journalctl -u "$MTDD_MGR_SERVICE" -n 10 --no-pager 2>/dev/null | sed 's/^/    /'
        return 1
    elif engine_is_binary; then
        log_error "Движок не запустился — проверьте логи: journalctl -u ${ENGINE_SERVICE} -n 50"
        journalctl -u "$ENGINE_SERVICE" -n 10 --no-pager 2>/dev/null | sed 's/^/    /'
        return 1
    else
        log_error "Контейнер не запустился — проверьте логи: docker logs ${CONTAINER_NAME}"
        docker ps -a --filter "name=^/${CONTAINER_NAME}$" --format '    status={{.Status}}  image={{.Image}}' 2>/dev/null || true
        return 1
    fi
}

# Полностью убрать собственный контейнер (образ и конфиг остаются).
# Нужно при переходе в reanimator и когда контейнер менеджера больше
# не используется, но продолжает держать порт.
remove_own_container() {
    mtdd_mgr_active && { mtdd_mgr_remove_service; return; }
    engine_is_binary && { binengine_remove_service; return; }
    _docker_remove_own_container
}

_docker_remove_own_container() {
    command -v docker &>/dev/null || { log_info "Docker не установлен — контейнера нет"; return 0; }
    local _st
    _st=$(docker inspect -f '{{.State.Status}}' "$CONTAINER_NAME" 2>/dev/null) || _st="absent"
    if [ "$_st" = "absent" ]; then
        log_info "Контейнер ${CONTAINER_NAME} отсутствует"
        return 0
    fi
    flush_traffic_to_disk 2>/dev/null || true
    docker update --restart=no "$CONTAINER_NAME" &>/dev/null || true
    docker stop --timeout 10 "$CONTAINER_NAME" &>/dev/null || true
    if docker rm -f "$CONTAINER_NAME" &>/dev/null; then
        log_success "Контейнер ${CONTAINER_NAME} остановлен и удалён"
        log_info "Образ и конфиг сохранены — контейнер поднимется заново при запуске"
        return 0
    fi
    log_error "Не удалось удалить контейнер ${CONTAINER_NAME}"
    return 1
}

stop_proxy_container() {
    mtdd_mgr_active && { mtdd_mgr_stop; return; }
    engine_is_binary && { binengine_stop; return; }
    if is_proxy_running; then
        flush_traffic_to_disk 2>/dev/null || true
        docker update --restart=no "$CONTAINER_NAME" &>/dev/null || true
        docker stop --timeout 10 "$CONTAINER_NAME" 2>/dev/null && log_success "Прокси остановлен" || { log_error "Не удалось остановить"; return 1; }
    else
        log_info "Прокси не запущен"
    fi
}

start_proxy_container() {
    if mtdd_mgr_active; then
        mtdd_mgr_running && { log_info "Прокси уже запущен"; return 0; }
        run_proxy_container || return 1
        shaping_restore 2>/dev/null || log_warn 'Не удалось восстановить ограничение скорости'
        return 0
    fi
    if engine_is_binary; then
        binengine_start || return 1
        shaping_restore 2>/dev/null || log_warn 'Не удалось восстановить ограничение скорости'
        return 0
    fi
    if is_proxy_running; then
        log_info "Прокси уже запущен"
        shaping_restore 2>/dev/null || log_warn 'Не удалось восстановить ограничение скорости'
        return 0
    fi
    remember_proxy_container_version
    docker rm -f "$CONTAINER_NAME" 2>/dev/null || true
    run_proxy_container || return 1
    shaping_restore 2>/dev/null || log_warn 'Не удалось восстановить ограничение скорости'
}

restart_proxy_container() {
    if mtdd_mgr_active; then
        mtdd_mgr_stop 2>/dev/null || true
        run_proxy_container || return 1
        shaping_restore 2>/dev/null || log_warn 'Не удалось восстановить ограничение скорости'
        return 0
    fi
    if engine_is_binary; then
        binengine_restart || return 1
        shaping_restore 2>/dev/null || log_warn 'Не удалось восстановить ограничение скорости'
        return 0
    fi
    remember_proxy_container_version
    stop_proxy_container 2>/dev/null || true
    docker rm -f "$CONTAINER_NAME" 2>/dev/null || true
    run_proxy_container || return 1
    shaping_restore 2>/dev/null || log_warn 'Не удалось восстановить ограничение скорости'
}

reload_proxy_config() {
    # mtdd: свой конфиг и синхронизация пользователей (lib/mtdd_mgr.sh).
    mtdd_mgr_active && { mtdd_mgr_reload_config; return; }
    # [web.limits] принадлежит процессу: SIGHUP её не применит, и движок
    # отвергнет конфиг, где профилей больше старого лимита.
    local _web_limits_before=""
    web_is_enabled 2>/dev/null && _web_limits_before=$(web_limits_fingerprint 2>/dev/null)
    generate_telemt_config || { log_error "Ошибка генерации конфига"; return 1; }
    if [ "$(shaping_config | jq -r '.enabled' 2>/dev/null)" = true ]; then
        shaping_restore 2>/dev/null || log_warn 'Не удалось обновить правила ограничения скорости'
    fi
    flush_traffic_to_disk 2>/dev/null || true
    if web_is_enabled 2>/dev/null && [ "$(web_limits_fingerprint 2>/dev/null)" != "$_web_limits_before" ]; then
        log_info "Изменились лимиты WEB — нужен перезапуск движка, горячей перезагрузки мало"
        restart_proxy_container
        return
    fi
    if [ -n "${_CH_EXPECT:-}" ] || [ "${1:-}" = --strict ]; then
        if is_proxy_running; then
            if engine_is_binary; then systemctl kill -s HUP "$ENGINE_SERVICE" || return 1
            else docker kill -s SIGHUP "$CONTAINER_NAME" >/dev/null || return 1; fi
        elif [ "${1:-}" = --strict ]; then
            return 1
        fi
    elif engine_is_binary; then
        binengine_reload
    else
        is_proxy_running && docker kill -s SIGHUP "$CONTAINER_NAME" 2>/dev/null || true
    fi
    log_info "Конфиг обновлён (горячая перезагрузка)"
}
