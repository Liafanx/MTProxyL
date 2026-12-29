#!/bin/bash
# MTProxyL — каталог параметров Telemt
# Формат: "section|key|type|default|hot_reload|validator|hint|description"
#
# Типы: bool, u8, u16, u32, u64, usize, f32, string, enum, custom
# Валидаторы:
#   bool                      — true/false
#   range:MIN:MAX             — целое в диапазоне MIN..MAX
#   range:MIN:MAX:positive    — целое > 0
#   enum:v1,v2,v3             — одно из перечисленных
#   url                       — должен начинаться с http:// или https://
#   ipv4                      — валидный IPv4
#   ipport                    — host:port или ip:port
#   path                      — непустая строка без ..
#   nonempty                  — непустая строка
#   any                       — любая строка
#   typed:тип                 — проверка и запись в TOML через _expert_typed_toml
#   custom:FUNCNAME           — вызвать функцию FUNCNAME "$value"

declare -a _EXPERT_CATALOG=()
source "${BASH_SOURCE[0]%/*}/web_hosts.sh"

_catalog() {
    _EXPERT_CATALOG+=("$1|$2|$3|$4|$5|$6|$7|$8")
}

# ── general ──────────────────────────────────────────────────
_catalog "general" "config_strict"            "bool"   "false"  "✘" "bool"                                    "true/false"                         "Отклонять неизвестные TOML-ключи при загрузке конфига"
_catalog "general" "prefer_ipv6"              "bool"   "false"  "✘" "bool"                                    "true/false (устарело, см. network.prefer)" "Устаревший флаг IPv6 (используйте network.prefer)"
_catalog "general" "fast_mode"                "bool"   "true"   "✘" "bool"                                    "true/false"                         "Включает быстрые оптимизированные маршруты"
_catalog "general" "use_middle_proxy"         "bool"   "true"   "✘" "bool"                                    "true/false"                         "Включает режим Middle-End; false = прямая DC-маршрутизация"
_catalog "general" "proxy_secret_path"        "string" "proxy-secret" "✘" "nonempty"                          "путь к файлу"                       "Путь к кэшу proxy-secret"
_catalog "general" "proxy_secret_url"         "string" "https://core.telegram.org/getProxySecret" "✘" "url"   "https://..."                        "URL для загрузки proxy-secret (для заблокированных регионов)"
_catalog "general" "proxy_config_v4_cache_path" "string" "cache/proxy-config-v4.txt" "✘" "nonempty"          "путь к файлу"                       "Путь к кэшу getProxyConfig (IPv4)"
_catalog "general" "proxy_config_v4_url"      "string" "https://core.telegram.org/getProxyConfig" "✘" "url"  "https://..."                        "URL для загрузки getProxyConfig (IPv4)"
_catalog "general" "proxy_config_v6_cache_path" "string" "cache/proxy-config-v6.txt" "✘" "nonempty"          "путь к файлу"                       "Путь к кэшу getProxyConfigV6 (IPv6)"
_catalog "general" "proxy_config_v6_url"      "string" "https://core.telegram.org/getProxyConfigV6" "✘" "url" "https://..."                       "URL для загрузки getProxyConfigV6 (IPv6)"
_catalog "general" "ad_tag"                   "string" ""       "✔" "custom:_validate_ad_tag"               "32 hex-символа"                     "Рекламная метка от @MTProxyBot (32 hex-символа)"
_catalog "general" "middle_proxy_nat_ip"      "string" ""       "✘" "custom:_validate_middle_proxy_nat_ip"  "IPv4 или IPv6 без порта"            "Публичный IP выхода к Middle Proxy, например через WG. Сброс возвращает автоматически выбранный адрес"
_catalog "general" "middle_proxy_nat_probe"   "bool"   "true"   "✘" "bool"                                    "true/false"                         "STUN-проверка NAT для обнаружения публичного IP"
_catalog "general" "stun_nat_probe_concurrency" "usize" "8"     "✘" "range:1:64"                             "1..64"                              "Макс. параллельных STUN-тестов"
_catalog "general" "middle_proxy_pool_size"   "usize"  "8"      "✘" "range:1:1024"                           "1..1024"                            "Размер пула ME writer"
_catalog "general" "middle_proxy_warm_standby" "usize" "16"     "✘" "range:0:1024"                           "0..1024"                            "Кол-во резервных ME-подключений"
_catalog "general" "me_init_retry_attempts"   "u32"    "0"      "✘" "range:0:1000000"                        "0 = неограничено"                   "Кол-во попыток инициализации ME (0 = бесконечно)"
_catalog "general" "me2dc_fallback"           "bool"   "true"   "✘" "bool"                                    "true/false"                         "Разрешить fallback на прямой DC, когда ME недоступен"
_catalog "general" "me2dc_fast"               "bool"   "false"  "✘" "bool"                                    "true/false"                         "Быстрый ME→Direct fallback для новых сессий"
_catalog "general" "me_keepalive_enabled"     "bool"   "true"   "✘" "bool"                                    "true/false"                         "Включить ME keepalive"
_catalog "general" "me_keepalive_interval_secs" "u64"  "8"      "✘" "range:1:3600"                           "секунды"                            "Интервал ME keepalive в секундах"
_catalog "general" "me_keepalive_jitter_secs" "u64"    "2"      "✘" "range:0:300"                            "секунды"                            "Джиттер keepalive в секундах"
_catalog "general" "me_keepalive_payload_random" "bool" "true"  "✘" "bool"                                    "true/false"                         "Случайный payload в keepalive-пакетах"
_catalog "general" "rpc_proxy_req_every"      "u64"    "0"      "✘" "custom:_validate_rpc_proxy_req"         "0 или 10..300"                      "Интервал RPC_PROXY_REQ (0 = отключено, иначе 10..300)"
_catalog "general" "tg_connect"               "u64"    "10"     "✘" "range:1:600"                            "секунды"                            "Таймаут подключения к Telegram upstream"
_catalog "general" "upstream_connect_retry_attempts" "u32" "2"  "✘" "range:1:100"                            "1..100"                             "Кол-во попыток подключения к upstream"
_catalog "general" "upstream_connect_retry_backoff_ms" "u64" "100" "✘" "range:0:60000"                       "миллисекунды"                       "Задержка между попытками подключения к upstream"
_catalog "general" "upstream_connect_budget_ms" "u64"  "3000"   "✘" "range:1:60000"                          "миллисекунды"                       "Общий лимит времени на одну попытку upstream"
_catalog "general" "upstream_unhealthy_fail_threshold" "u32" "5" "✘" "range:1:1000"                          "1..1000"                            "Кол-во неудач до пометки upstream как нездорового"
_catalog "general" "upstream_connect_failfast_hard_errors" "bool" "false" "✘" "bool"                          "true/false"                         "Пропускать повторные попытки при постоянных ошибках"
_catalog "general" "log_level"                "enum"   "silent" "✔" "enum:debug,verbose,normal,silent"       "debug/verbose/normal/silent"        "Уровень детализации логов (MTProxyL: silent)"
_catalog "general" "disable_colors"           "bool"   "false"  "✘" "bool"                                    "true/false"                         "Отключить ANSI-цвета в логах"
_catalog "general" "rst_on_close"             "enum"   "off"    "✘" "enum:off,errors,always"                 "off/errors/always"                  "Поведение SO_LINGER(0) при закрытии соединений"
_catalog "general" "update_every"             "u64"    "300"    "✔" "range:1:86400"                          "секунды"                            "Интервал обновления ME-updater"
_catalog "general" "me_reinit_every_secs"     "u64"    "900"    "✔" "range:10:86400"                         "секунды"                            "Интервал повторной инициализации ME"
_catalog "general" "me_floor_mode"            "enum"   "adaptive" "✔" "enum:static,adaptive"                 "static/adaptive"                    "Режим нижнего порога ME writer"
_catalog "general" "me_writer_pick_mode"      "enum"   "p2c"    "✔" "enum:sorted_rr,p2c"                    "sorted_rr/p2c"                      "Режим выбора ME writer"
_catalog "general" "me_writer_pick_sample_size" "u8"   "3"      "✔" "range:2:4"                              "2..4"                               "Кол-во кандидатов для выбора writer в режиме p2c"
_catalog "general" "me_socks_kdf_policy"      "enum"   "strict" "✔" "enum:strict,compat"                    "strict/compat"                      "Политика KDF для ME-handshake"
_catalog "general" "me_bind_stale_mode"       "enum"   "ttl"    "✔" "enum:never,ttl,always"                 "never/ttl/always"                   "Политика биндов к устаревшим writer"
_catalog "general" "me_bind_stale_ttl_secs"   "u64"    "90"     "✔" "range:0:86400"                          "секунды"                            "TTL для биндов к устаревшим writer (режим ttl)"
_catalog "general" "me_instadrain"            "bool"   "false"  "✔" "bool"                                    "true/false"                         "Принудительно удалять устаревшие writer сразу"
_catalog "general" "me_pool_drain_threshold"  "u64"    "32"     "✔" "range:0:10000"                          "0 = отключено"                      "Макс. устаревших writer перед принудительным закрытием"
_catalog "general" "me_pool_drain_ttl_secs"   "u64"    "90"     "✔" "range:0:86400"                          "секунды, 0 = отключено"             "Drain-TTL для устаревших ME writer"
_catalog "general" "proxy_secret_len_max"     "usize"  "256"    "✔" "range:32:4096"                          "32..4096 байт"                      "Макс. длина proxy-secret"
_catalog "general" "hardswap"                 "bool"   "true"   "✔" "bool"                                    "true/false"                         "Стратегия ME-hardswap на основе генерации"
_catalog "general" "me_config_stable_snapshots" "u8"   "2"      "✔" "range:1:255"                            "1..255"                             "Кол-во одинаковых снимков ME перед применением"
_catalog "general" "me_config_apply_cooldown_secs" "u64" "300"  "✔" "range:0:86400"                          "секунды, 0 = без cooldown"          "Время восстановления между обновлениями ME endpoint map"
_catalog "general" "proxy_secret_stable_snapshots" "u8" "2"     "✔" "range:1:255"                            "1..255"                             "Кол-во одинаковых proxy-secret снимков для ротации"
_catalog "general" "proxy_secret_rotate_runtime" "bool" "true"  "✔" "bool"                                    "true/false"                         "Включить runtime ротацию proxy-secret"
_catalog "general" "me_reinit_singleflight"   "bool"   "true"   "✔" "bool"                                    "true/false"                         "Упорядочивать циклы повторной инициализации ME"
_catalog "general" "me_reinit_coalesce_window_ms" "u64" "200"   "✔" "range:0:60000"                          "миллисекунды"                       "Время объединения триггеров перед reinit"
_catalog "general" "me_deterministic_writer_sort" "bool" "true" "✔" "bool"                                    "true/false"                         "Детерминированная сортировка при выборе writer"
_catalog "general" "me_route_backpressure_enabled" "bool" "false" "✔" "bool"                                  "true/false"                         "Адаптивные таймауты при backpressure"
_catalog "general" "me_route_fairshare_enabled" "bool" "false"  "✔" "bool"                                    "true/false"                         "Справедливое распределение нагрузки маршрутизации"
_catalog "general" "me_route_no_writer_mode"  "enum"   "hybrid_async_persistent" "✘" "enum:async_recovery_failfast,inline_recovery_legacy,hybrid_async_persistent" "async_recovery_failfast/inline_recovery_legacy/hybrid_async_persistent" "Поведение маршрута без доступных writer"
_catalog "general" "me_adaptive_floor_idle_secs" "u64" "90"     "✔" "range:0:86400"                          "секунды"                            "Время простоя для снижения adaptive floor"
_catalog "general" "me_adaptive_floor_writers_per_core_total" "u16" "48" "✔" "range:1:65535"                  "1..65535"                           "Лимит writer на ядро CPU в adaptive режиме"
_catalog "general" "me_adaptive_floor_max_active_writers_global" "u32" "256" "✔" "range:1:65535"              "1..65535"                           "Глобальный лимит активных ME writer"
_catalog "general" "me_adaptive_floor_max_warm_writers_global" "u32" "256" "✔" "range:1:65535"                "1..65535"                           "Глобальный лимит warm ME writer"
_catalog "general" "me_pool_min_fresh_ratio"  "f32"    "0.8"    "✔" "custom:_validate_f32_0_1"               "0.0..1.0"                           "Мин. коэффициент свежего покрытия DC перед drain"
_catalog "general" "me_single_endpoint_shadow_writers" "u8" "2" "✔" "range:0:32"                              "0..32"                              "Доп. резервные writer для DC с одним endpoint"
_catalog "general" "me_single_endpoint_outage_mode_enabled" "bool" "true" "✔" "bool"                          "true/false"                         "Агрессивное восстановление при сбое единственного endpoint"
_catalog "general" "me_single_endpoint_outage_disable_quarantine" "bool" "true" "✔" "bool"                     "true/false"                         "Игнорировать карантин endpoint в outage-режиме"
_catalog "general" "me_single_endpoint_outage_backoff_min_ms" "u64" "250" "✔" "range:1:60000"                  "миллисекунды > 0"                   "Мин. задержка reconnect backoff в outage-режиме"
_catalog "general" "me_single_endpoint_outage_backoff_max_ms" "u64" "3000" "✔" "range:1:300000"               "миллисекунды > min"                 "Макс. задержка reconnect backoff в outage-режиме"
_catalog "general" "data_path" "string" "" "✘" "typed:path" "путь без .." "Каталог данных telemt"
_catalog "general" "quota_state_path" "string" "telemt.limit.json" "✘" "typed:path" "путь без .." "Файл состояния квот. Собственный путь заменит путь MTProxyL"
_catalog "general" "middle_proxy_nat_stun" "string" "" "✘" "typed:endpoint" "хост:порт" "Устаревший сервер STUN, вместо него используйте network.stun_servers"
_catalog "general" "middle_proxy_nat_stun_servers" "string[]" "" "✘" "typed:endpoints" "хост:порт через запятую" "Устаревший список STUN, вместо него используйте network.stun_servers"
_catalog "general" "me_writer_cmd_channel_capacity" "usize" "4096" "✘" "range:1:16384" "1..16384" "Размер очереди команд на одно соединение с Middle Proxy"
_catalog "general" "me_writer_byte_budget_bytes" "usize" "33570816" "✘" "typed:writer" "кратно 16384, до 268435456" "Бюджет записи в Middle Proxy, зависит от max_client_frame"
_catalog "general" "me_route_channel_capacity" "usize" "768" "✘" "range:1:8192" "1..8192" "Размер очереди сообщений одного маршрута"
_catalog "general" "me_c2me_channel_capacity" "usize" "1024" "✘" "range:1:8192" "1..8192, фактический минимум 128" "Размер очереди от клиента к Middle Proxy. При 1..127 Telemt использует 128 мест, сохраняя исходное значение"
_catalog "general" "me_c2me_send_timeout_ms" "u64" "4000" "✘" "range:0:60000" "0..60000 мс, 0 отключает таймер" "В Telemt 3.5.18+ это общий таймаут ожидания свободного места в очереди и доступного объёма данных для одной отправки в Middle Proxy"
_catalog "general" "me_reader_route_data_wait_ms" "u64" "2" "✔" "range:0:20" "0..20" "Ожидание байтов и места в очереди на каждой попытке передачи данных от Middle Proxy, мс"
_catalog "general" "me_d2c_flush_batch_max_frames" "usize" "32" "✔" "range:1:512" "1..512" "Максимум кадров за одну запись клиенту"
_catalog "general" "me_d2c_flush_batch_max_bytes" "usize" "131072" "✔" "range:4096:2097152" "4096..2097152" "Максимальный размер пакета записи клиенту, байт"
_catalog "general" "me_d2c_flush_batch_max_delay_us" "u64" "500" "✔" "range:0:5000" "0..5000" "Задержка накопления данных перед записью клиенту, мкс"
_catalog "general" "me_d2c_ack_flush_immediate" "bool" "true" "✔" "bool" "true/false" "Отправлять подтверждения клиенту сразу"
_catalog "general" "me_quota_soft_overshoot_bytes" "u64" "65536" "✔" "range:0:16777216" "0..16777216" "Допустимое превышение квоты при пакетной записи, байт"
_catalog "general" "me_d2c_frame_buf_shrink_threshold_bytes" "usize" "262144" "✔" "range:4096:16777216" "4096..16777216" "Порог уменьшения буфера кадров, байт"
_catalog "general" "direct_relay_copy_buf_c2s_bytes" "usize" "65536" "✔" "range:4096:1048576" "4096..1048576" "Буфер прямой передачи от клиента к серверу, байт"
_catalog "general" "direct_relay_copy_buf_s2c_bytes" "usize" "262144" "✔" "range:8192:2097152" "8192..2097152" "Буфер прямой передачи от сервера к клиенту, байт"
_catalog "general" "direct_relay_buffer_budget_max_bytes" "usize" "0" "✘" "typed:relay" "0 или 16777216..2147483648 с шагом 4096" "Общий бюджет буферов прямой передачи, байт"
_catalog "general" "crypto_pending_buffer" "usize" "262144" "✘" "range:0:9223372036854775807" "целое от 0" "Байт в буфере данных, ожидающих шифрования"
_catalog "general" "max_client_frame" "usize" "16777216" "✘" "range:4096:16777216" "4096..16777216" "Максимальный размер клиентского кадра, байт"
_catalog "general" "desync_all_full" "bool" "false" "✔" "bool" "true/false" "Подробно записывать каждый случай рассинхронизации шифрования"
_catalog "general" "beobachten" "bool" "true" "✘" "bool" "true/false" "Вести журнал наблюдений за подключениями"
_catalog "general" "beobachten_minutes" "u64" "10" "✘" "range:1:9223372036854775807" "целое от 1" "Интервал наблюдения, минуты"
_catalog "general" "beobachten_flush_secs" "u64" "15" "✘" "range:1:9223372036854775807" "целое от 1" "Интервал записи наблюдений на диск, секунды"
_catalog "general" "beobachten_file" "string" "beobachten.txt" "✘" "typed:path" "путь без .." "Файл журнала наблюдений"
_catalog "general" "me_warmup_stagger_enabled" "bool" "true" "✘" "bool" "true/false" "Запускать соединения с Middle Proxy поэтапно"
_catalog "general" "me_warmup_step_delay_ms" "u64" "500" "✘" "range:0:9223372036854775807" "целое от 0" "Пауза между этапами подключения, мс"
_catalog "general" "me_warmup_step_jitter_ms" "u64" "300" "✘" "range:0:9223372036854775807" "целое от 0" "Случайная добавка к паузе между этапами, мс"
_catalog "general" "me_reconnect_max_concurrent_per_dc" "u32" "8" "✘" "range:0:4294967295" "0..4294967295" "Максимум одновременных переподключений к одному DC"
_catalog "general" "me_reconnect_backoff_base_ms" "u64" "500" "✘" "range:0:9223372036854775807" "целое от 0" "Начальная задержка перед повторным подключением, мс"
_catalog "general" "me_reconnect_backoff_cap_ms" "u64" "30000" "✘" "range:0:9223372036854775807" "целое от 0" "Верхняя граница задержки переподключения, мс"
_catalog "general" "me_reconnect_fast_retry_count" "u32" "16" "✘" "range:0:4294967295" "0..4294967295" "Число быстрых повторных попыток"
_catalog "general" "me_single_endpoint_shadow_rotate_every_secs" "u64" "900" "✔" "range:0:9223372036854775807" "целое от 0" "Период смены резервных соединений при одном адресе, секунды. 0 отключает смену"
_catalog "general" "me_adaptive_floor_min_writers_single_endpoint" "u8" "1" "✔" "range:1:32" "1..32" "Минимум соединений записи для DC с одним адресом"
_catalog "general" "me_adaptive_floor_min_writers_multi_endpoint" "u8" "1" "✔" "range:1:32" "1..32" "Минимум соединений записи для DC с несколькими адресами"
_catalog "general" "me_adaptive_floor_recover_grace_secs" "u64" "180" "✔" "range:0:9223372036854775807" "целое от 0" "Время ожидания перед восстановлением размера пула, секунды"
_catalog "general" "me_adaptive_floor_cpu_cores_override" "u16" "0" "✔" "range:0:65535" "0..65535" "Число ядер для расчёта пула. 0 определяет автоматически"
_catalog "general" "me_adaptive_floor_max_extra_writers_single_per_core" "u16" "1" "✔" "range:0:65535" "0..65535" "Дополнительные соединения на ядро при одном адресе"
_catalog "general" "me_adaptive_floor_max_extra_writers_multi_per_core" "u16" "2" "✔" "range:0:65535" "0..65535" "Дополнительные соединения на ядро при нескольких адресах"
_catalog "general" "me_adaptive_floor_max_active_writers_per_core" "u16" "64" "✔" "range:1:65535" "1..65535" "Предел активных соединений записи на ядро"
_catalog "general" "me_adaptive_floor_max_warm_writers_per_core" "u16" "64" "✔" "range:1:65535" "1..65535" "Предел готовых резервных соединений на ядро"
_catalog "general" "stun_iface_mismatch_ignore" "bool" "false" "✘" "bool" "true/false" "Игнорировать несовпадение интерфейса при проверке STUN"
_catalog "general" "unknown_dc_log_path" "string" "unknown-dc.txt" "✘" "typed:path" "путь без .." "Файл журнала неизвестных DC"
_catalog "general" "unknown_dc_file_log_enabled" "bool" "false" "✘" "bool" "true/false" "Записывать неизвестные DC в файл"
_catalog "general" "me_route_backpressure_base_timeout_ms" "u64" "25" "✔" "range:1:5000" "1..5000" "Ожидание при заполнении очереди маршрута, мс"
_catalog "general" "me_route_backpressure_high_timeout_ms" "u64" "120" "✔" "range:1:5000" "1..5000" "Ожидание при высокой нагрузке, не меньше базового, мс"
_catalog "general" "me_route_backpressure_high_watermark_pct" "u8" "80" "✔" "range:1:100" "1..100" "Порог высокой загрузки очереди, проценты"
_catalog "general" "me_health_interval_ms_unhealthy" "u64" "1000" "✔" "range:1:9223372036854775807" "целое от 1" "Интервал проверки недоступных узлов, мс"
_catalog "general" "me_health_interval_ms_healthy" "u64" "3000" "✔" "range:1:9223372036854775807" "целое от 1" "Интервал проверки доступных узлов, мс"
_catalog "general" "me_admission_poll_ms" "u64" "1000" "✔" "range:1:9223372036854775807" "целое от 1" "Интервал проверки готовности пула к приёму подключений, мс"
_catalog "general" "me_warn_rate_limit_ms" "u64" "5000" "✔" "range:1:9223372036854775807" "целое от 1" "Минимальная пауза между повторными предупреждениями, мс"
_catalog "general" "me_route_no_writer_wait_ms" "u64" "250" "✘" "range:10:5000" "10..5000" "Ожидание свободного соединения записи, мс"
_catalog "general" "me_route_hybrid_max_wait_ms" "u64" "3000" "✘" "range:50:60000" "50..60000" "Предельное ожидание маршрута в гибридном режиме, мс"
_catalog "general" "me_route_blocking_send_timeout_ms" "u64" "250" "✘" "range:1:5000" "1..5000" "Таймаут блокирующей отправки в маршрут, мс"
_catalog "general" "me_route_inline_recovery_attempts" "u32" "3" "✘" "range:1:4294967295" "1..4294967295" "Попытки восстановить маршрут при отправке"
_catalog "general" "me_route_inline_recovery_wait_ms" "u64" "3000" "✘" "range:10:30000" "10..30000" "Ожидание восстановления маршрута при отправке, мс"
_catalog "general" "fast_mode_min_tls_record" "usize" "0" "✘" "range:0:9223372036854775807" "целое от 0" "Минимальный размер TLS-записи для fast mode, байт. 0 снимает ограничение"
_catalog "general" "me_hardswap_warmup_delay_min_ms" "u64" "1000" "✔" "range:0:9223372036854775807" "целое от 0" "Минимальная задержка подготовки нового пула, мс"
_catalog "general" "me_hardswap_warmup_delay_max_ms" "u64" "2000" "✔" "range:1:9223372036854775807" "целое от 1" "Максимальная задержка подготовки нового пула, мс"
_catalog "general" "me_hardswap_warmup_extra_passes" "u8" "3" "✔" "range:0:10" "0..10" "Дополнительные проходы подготовки нового пула"
_catalog "general" "me_hardswap_warmup_pass_backoff_base_ms" "u64" "500" "✔" "range:1:9223372036854775807" "целое от 1" "Базовая пауза между проходами подготовки, мс"
_catalog "general" "me_snapshot_require_http_2xx" "bool" "true" "✔" "bool" "true/false" "Принимать конфигурацию Middle Proxy только при успешном HTTP-ответе"
_catalog "general" "me_snapshot_reject_empty_map" "bool" "true" "✔" "bool" "true/false" "Отклонять пустую карту серверов"
_catalog "general" "me_snapshot_min_proxy_for_lines" "u32" "1" "✔" "range:1:4294967295" "1..4294967295" "Минимальное число строк proxy_for для принятия конфигурации"
_catalog "general" "me_secret_atomic_snapshot" "bool" "true" "✔" "bool" "true/false" "Применять новый секрет Middle Proxy вместе с конфигурацией"
_catalog "general" "me_pool_drain_soft_evict_enabled" "bool" "true" "✘" "bool" "true/false" "Постепенно освобождать соединения старого пула"
_catalog "general" "me_pool_drain_soft_evict_grace_secs" "u64" "10" "✘" "range:0:3600" "0..3600" "Отсрочка освобождения старого пула, секунды"
_catalog "general" "me_pool_drain_soft_evict_per_writer" "u8" "2" "✘" "range:1:16" "1..16" "Предел освобождений на одно соединение записи"
_catalog "general" "me_pool_drain_soft_evict_budget_per_core" "u16" "16" "✘" "range:1:64" "1..64" "Предел освобождений на ядро"
_catalog "general" "me_pool_drain_soft_evict_cooldown_ms" "u64" "1000" "✘" "range:1:9223372036854775807" "целое от 1" "Пауза между освобождениями соединений, мс"
_catalog "general" "me_reinit_drain_timeout_secs" "u64" "90" "✔" "range:0:9223372036854775807" "целое от 0" "Время на завершение работы старого пула, секунды"
_catalog "general" "proxy_secret_auto_reload_secs" "u64" "3600" "✔" "range:0:9223372036854775807" "целое от 0" "Устаревший интервал обновления секрета, секунды. Используйте update_every"
_catalog "general" "proxy_config_auto_reload_secs" "u64" "3600" "✔" "range:0:9223372036854775807" "целое от 0" "Устаревший интервал обновления конфигурации, секунды. Используйте update_every"
_catalog "general" "me_reinit_max_concurrency" "usize" "2" "✔" "range:1:8" "1..8" "Число параллельных операций пересоздания пула"
_catalog "general" "me_reinit_trigger_channel" "usize" "64" "✘" "range:1:4096" "1..4096" "Размер очереди запросов пересоздания пула"
_catalog "general" "ntp_check" "bool" "true" "✘" "bool" "true/false" "Сверять системное время с NTP"
_catalog "general" "ntp_servers" "string[]" "pool.ntp.org" "✘" "typed:hosts" "имена или IP через запятую" "Адреса серверов точного времени"
_catalog "general" "auto_degradation_enabled" "bool" "true" "✘" "bool" "true/false" "Автоматически переключаться на прямые подключения при недоступности Middle Proxy"
_catalog "general" "degradation_min_unavailable_dc_groups" "u8" "2" "✘" "range:0:255" "0..255" "Порог недоступных групп DC для переключения"

# ── general.modes ─────────────────────────────────────────────
_catalog "general.modes" "classic"  "bool" "false" "✘" "bool" "true/false" "Классический режим MTProxy"
_catalog "general.modes" "secure"   "bool" "false" "✘" "bool" "true/false" "Защищённый режим (dd-ссылки)"
_catalog "general.modes" "tls"      "bool" "true"  "✘" "bool" "true/false" "Режим TLS (ee-ссылки)"

# ── general.links ─────────────────────────────────────────────
_catalog "general.links" "public_host" "string" ""    "✘" "any"           "домен или IP"  "Публичный хост для tg://-ссылок"
_catalog "general.links" "public_port" "u16"    ""    "✘" "range:1:65535" "1..65535"      "Публичный порт для tg://-ссылок"
_catalog "general.links" "show" "string" "*" "✘" "typed:links" "имена через запятую, @all или @none" "Чьи ссылки telemt выводит при запуске"

# ── general.telemetry ─────────────────────────────────────────
_catalog "general.telemetry" "core_enabled"  "bool"  "true"   "✔" "bool"                    "true/false"            "Включить метрики ядра"
_catalog "general.telemetry" "user_enabled"  "bool"  "true"   "✔" "bool"                    "true/false"            "Включить метрики по пользователям"
_catalog "general.telemetry" "me_level"      "enum"  "normal" "✔" "enum:silent,normal,debug" "silent/normal/debug"  "Уровень телеметрии Middle-End"

# ── network ───────────────────────────────────────────────────
_catalog "network" "ipv4"              "bool"  "true"  "✘" "bool"          "true/false"            "Включить IPv4-подключения"
_catalog "network" "ipv6"              "bool"  "false" "✘" "bool"          "true/false"            "Включить IPv6-подключения"
_catalog "network" "prefer"            "u8"    "4"     "✘" "enum:4,6"     "4/6"                   "Предпочтительный IP-протокол"
_catalog "network" "multipath"         "bool"  "false" "✘" "bool"          "true/false"            "Включить multipath сетевое поведение"
_catalog "network" "stun_use"          "bool"  "true"  "✘" "bool"          "true/false"            "Глобальный переключатель STUN"
_catalog "network" "stun_tcp_fallback" "bool"  "true"  "✘" "bool"          "true/false"            "Резервный TCP для STUN если UDP недоступен"
_catalog "network" "cache_public_ip_path" "string" "cache/public_ip.txt" "✘" "nonempty"  "путь"   "Путь к кэшу определённого публичного IP"
_catalog "network" "stun_servers" "string[]" "" "✘" "typed:endpoints" "хост:порт через запятую" "STUN-серверы для определения внешнего адреса"
_catalog "network" "http_ip_detect_urls" "string[]" "https://ifconfig.me/ip,https://api.ipify.org" "✘" "typed:urls" "HTTP(S) URL через запятую" "Сервисы для определения внешнего адреса"
_catalog "network" "dns_overrides" "string[]" "" "✔" "typed:dns" "example.org:443:192.0.2.1" "Подмена адресов для запросов telemt. До 4096 записей через запятую"

# ── server ────────────────────────────────────────────────────
_catalog "server" "port"                         "u16"    "443"   "✘" "range:1:65535"                         "1..65535"                           "Порт прослушивания прокси"
_catalog "server" "listen_addr_ipv4"             "string" "0.0.0.0" "✘" "ipv4"                               "IPv4-адрес"                         "Прослушиваемый IPv4-адрес"
_catalog "server" "listen_addr_ipv6"             "string" "::"    "✘" "any"                                   "IPv6-адрес или ::"                  "Прослушиваемый IPv6-адрес"
_catalog "server" "listen_unix_sock"             "string" ""      "✘" "any"                                   "путь к unix-сокету"                 "Путь к Unix-сокету для прослушивания"
_catalog "server" "listen_unix_sock_perm"        "string" ""      "✘" "custom:_validate_octal_perm"           "0666/0777/0600 и т.д."              "Права доступа для Unix-сокета (восьмеричная строка)"
_catalog "server" "listen_tcp"                   "bool"   ""      "✘" "bool"                                  "true/false (или пусто = авто)"      "Явное включение/отключение TCP-прослушивания"
_catalog "server" "client_mss"                   "string" ""      "✘" "custom:_validate_client_mss"           "extreme-low/tspu/2in8/88..4096"     "MSS для входящих TCP-клиентов"
_catalog "server" "client_mss_bulk"              "string" ""      "✘" "custom:_validate_client_mss"           "extreme-low/tspu/2in8/88..4096"     "MSS для основной передачи. Должен быть больше client_mss каждого входа, где тот задан"
_catalog "server" "proxy_protocol"               "bool"   "false" "✘" "bool"                                  "true/false"                         "Включить PROXY protocol от HAProxy"
_catalog "server" "proxy_protocol_header_timeout_ms" "u64" "500"  "✘" "range:1:60000"                         "миллисекунды > 0"                   "Таймаут чтения PROXY-заголовка"
_catalog "server" "proxy_protocol_trusted_cidrs" "string[]" ""    "✘" "custom:_validate_cidr_list"            "127.0.0.1/32,10.0.0.5/32"          "CIDR, которым разрешено передавать PROXY protocol"
_catalog "server" "metrics_port"                 "u16"    ""      "✘" "range:1:65535"                         "1..65535"                           "Порт endpoint метрик Prometheus"
_catalog "server" "metrics_listen"               "string" ""      "✘" "custom:_validate_ipport"               "IP:PORT"                            "Полный адрес метрик (переопределяет metrics_port)"
_catalog "server" "metrics_whitelist"            "string[]" "127.0.0.1/32,::1/128" "✘" "custom:_validate_cidr_list" "127.0.0.1/32,::1/128"        "CIDR, которым разрешён доступ к метрикам"
_catalog "server" "max_connections"              "u32"    "10000" "✘" "range:0:10000000"                      "0 = без ограничений"                "Макс. одновременных клиентских соединений"
_catalog "server" "accept_permit_timeout_ms"     "u64"    "250"   "✘" "range:0:60000"                         "0 = без ограничений"                "Таймаут ожидания разрешения на подключение"
_catalog "server" "listen_backlog"               "u32"    "1024"  "✘" "range:0:65535"                         "0 = системный дефолт"               "Значение backlog для listen(2)"
_catalog "server" "client_mss_prefix" "string" "" "✘" "typed:prefix" "full, server-hello или 1..65535 байт" "Начальная часть ответа для client_mss в Telemt 3.5.18+. Требуется client_mss_bulk. По умолчанию full"

# ── web.limits ────────────────────────────────────────────────
# Вся таблица process-owned: применяется только перезапуском движка.
_catalog "web.limits" "max_header_bytes"          "usize" "16384"     "✘" "range:1024:1048576"     "1024..1048576"      "Макс. размер заголовка одного HTTP-запроса"
_catalog "web.limits" "max_body_bytes"            "usize" "2097152"   "✘" "range:1024:67108864"    "не меньше client_max_body_size у nginx" "Макс. размер собранного carrier body"
_catalog "web.limits" "max_frame_payload_bytes"   "usize" "1048576"   "✘" "range:1024:16777216"    "1024..16777216"     "Макс. payload одного WEB frame"
_catalog "web.limits" "carrier_batch_bytes"       "usize" "2097152"   "✘" "range:1024:33554432"    "1024..33554432"     "Макс. закодированный downlink batch"
_catalog "web.limits" "max_frames_per_body"       "usize" "4096"      "✘" "range:1:65536"          "1..65536"           "Макс. число frames в одном carrier body"
_catalog "web.limits" "max_http_connections"      "usize" "1024"      "✘" "range:1:1048576"        "1..1048576"         "Принятые WEB HTTP-соединения на процесс"
_catalog "web.limits" "max_http_handlers"         "usize" "512"       "✘" "range:2:262144"         "для https-lanes минимум 2" "Одновременно выполняемые HTTP handlers"
_catalog "web.limits" "websocket_bytes_global"    "usize" "268435456" "✘" "range:65536:4294967296" "подбюджет внутри pending_bytes_global" "Байты WebSocket codec и staging на процесс"
_catalog "web.limits" "websocket_http_connection_reserve" "usize" "64" "✘" "range:0:65536"         "0..65536"           "Соединения, недоступные WebSocket upgrade"
_catalog "web.limits" "max_sessions_global"       "usize" "128"       "✘" "range:1:1048576"        "1..1048576"         "Активные WEB-сессии на процесс"
_catalog "web.limits" "max_sessions_per_ip"       "usize" "16"        "✘" "range:1:65536"          "1..65536"           "Активные сессии одного адреса клиента"
_catalog "web.limits" "max_streams_per_session"   "usize" "128"       "✘" "range:1:65536"          "1..65536"           "Logical streams на одну сессию"
_catalog "web.limits" "max_streams_global"        "usize" "4096"      "✘" "range:1:1048576"        "1..1048576"         "Logical streams на процесс"
_catalog "web.limits" "pending_bytes_per_session" "usize" "33554432"  "✘" "range:65536:4294967296" "не больше глобального" "Байты в очередях одной сессии"
_catalog "web.limits" "pending_bytes_global"      "usize" "536870912" "✘" "range:65536:4294967296" "укладывается в memory_envelope_bytes" "Байты в очередях всего процесса"
_catalog "web.limits" "max_bootstraps_global"     "usize" "512"       "✘" "range:1:1048576"        "1..1048576"         "Активные bootstrap-учётки на процесс"
_catalog "web.limits" "max_bootstraps_per_ip"     "usize" "64"        "✘" "range:1:65536"          "1..65536"           "Активные bootstrap-учётки на адрес"
_catalog "web.limits" "memory_envelope_bytes"     "usize" "1342177280" "✘" "range:1048576:4294967296" "максимум 4 ГиБ"   "Заявленный envelope памяти WEB"
_catalog "web.limits" "new_sessions_per_minute"   "u32"   "600"       "✘" "range:1:1000000"        "1..1000000"         "Устойчивая скорость создания сессий"
_catalog "web.limits" "new_streams_per_minute"    "u32"   "6000"      "✘" "range:1:10000000"       "1..10000000"        "Устойчивая скорость создания streams"
_catalog "web.limits" "debug_records_capacity"    "usize" "65536"     "✘" "range:1:1048576"        "1..1048576"         "Сколько debug-записей хранит /web-status"
_catalog "web.limits" "debug_bytes_global"        "usize" "67108864"  "✘" "range:4096:4294967296"  "минимум 4096"       "Байтовая граница debug-данных WEB"
_catalog "web.limits" "max_profiles"              "usize" "32"        "✘" "range:1:65536"          "профиль на каждого пользователя" "Профили WEB всех vhosts — их столько же, сколько пользователей"
_catalog "web.limits" "max_vhosts"                "usize" "8"         "✘" "range:1:1024"           "1..1024"            "Сколько виртуальных хостов WEB разрешено"
_catalog "web.limits" "max_lane_open_waits_per_session" "usize" "16"  "✘" "range:1:65536"          "1..65536"           "Downlink-poll'ов, ждущих OPEN своей lane"
_catalog "web.limits" "pending_bytes_per_lane"    "usize" "8388608"   "✘" "range:65536:4294967296" "не больше сессионного" "Байты очереди одной независимой lane"
_catalog "web.limits" "pending_items_per_lane"    "usize" "1024"      "✘" "range:1:1048576"        "1..1048576"         "Элементы очереди одной независимой lane"
_catalog "web.limits" "websocket_admission_watermark_pct" "u8" "75"   "✘" "range:1:100"            "1..100"             "Порог бюджета WebSocket для новых сессий (%)"
_catalog "web.limits" "websocket_eviction_watermark_pct"  "u8" "90"   "✘" "range:1:100"            "выше admission"     "Порог, после которого WebSocket вытесняются (%)"
_catalog "web.limits" "max_websocket_evictions_in_flight" "usize" "8" "✘" "range:1:65536"          "1..65536"           "Одновременных вытеснений WebSocket"
_catalog "web.limits" "max_carrier_learning_entries" "usize" "4096"   "✘" "range:1:1048576"        "1..1048576"         "Записей обучения carrier на процесс"
_catalog "web.limits" "max_body_readers"          "usize" "32"        "✘" "range:1:65536"          "1..65536"           "Одновременно собираемых тел запросов"
_catalog "web.limits" "max_body_bytes_global"     "usize" "67108864"  "✘" "range:65536:4294967296" "укладывается в envelope" "Общий байтовый резерв собранных тел"
_catalog "web.limits" "max_stream_handshakes"     "usize" "256"       "✘" "range:1:1048576"        "1..1048576"         "Одновременных внутренних MTProxy-рукопожатий"
_catalog "web.limits" "max_tombstones_per_session" "usize" "4096"     "✘" "range:1:1048576"        "1..1048576"         "Закрытых stream ID, помнимых сессией"
_catalog "web.limits" "pending_items_per_session" "usize" "16384"     "✘" "range:1:1048576"        "не больше глобального" "Элементы в очередях одной сессии"
_catalog "web.limits" "pending_items_global"      "usize" "262144"    "✘" "range:1:16777216"       "1..16777216"        "Элементы в очередях всего процесса"
_catalog "web.limits" "control_bytes_per_session" "usize" "262144"    "✘" "range:4096:1073741824"  "не больше глобального" "Резерв сессии только под control frames"
_catalog "web.limits" "control_bytes_global"      "usize" "16777216"  "✘" "range:4096:4294967296"  "4096..4 ГиБ"        "Резерв процесса только под control frames"
_catalog "web.limits" "max_static_files"          "usize" "4096"      "✘" "range:1:1048576"        "1..1048576"         "Файлов в снимке сайта-заглушки"
_catalog "web.limits" "max_static_file_bytes"     "usize" "8388608"   "✘" "range:1024:1073741824"  "1 КиБ..1 ГиБ"       "Максимальный размер одного файла заглушки"
_catalog "web.limits" "max_static_bytes"          "usize" "67108864"  "✘" "range:1024:4294967296"  "укладывается в envelope" "Размер снимков заглушки всех vhosts"
_catalog "web.limits" "new_bootstraps_per_minute" "u32"   "1200"      "✘" "range:1:10000000"       "1..10000000"        "Устойчивая скорость выдачи bootstrap"
_catalog "web.limits" "new_bootstraps_burst"      "u32"   "256"       "✘" "range:1:1000000"        "1..1000000"         "Всплеск выдачи bootstrap"
_catalog "web.limits" "new_sessions_burst"        "u32"   "128"       "✘" "range:1:1000000"        "1..1000000"         "Всплеск создания сессий"
_catalog "web.limits" "new_streams_burst"         "u32"   "512"       "✘" "range:1:1000000"        "1..1000000"         "Всплеск создания logical streams"
_catalog "web.limits" "max_http_overload_connections" "usize" "64" "✘" "range:1:1048576" "1..1048576" "Число HTTP-соединений, ожидающих обработки при перегрузке"

# ── web.timeouts ──────────────────────────────────────────────
# Всё в секундах, диапазон 1..3600. Самый долгий запрос должен быть меньше
# http_idle_secs, иначе движок отвергнет конфиг.
_catalog "web.timeouts" "header_secs"             "u64" "10"  "✔" "range:1:3600" "1..3600"          "Получение полного заголовка запроса"
_catalog "web.timeouts" "body_secs"               "u64" "30"  "✔" "range:1:3600" "1..3600"          "Сбор одного carrier body"
_catalog "web.timeouts" "stream_handshake_secs"   "u64" "10"  "✔" "range:1:3600" "1..3600"          "Внутреннее MTProxy-рукопожатие"
_catalog "web.timeouts" "stream_first_byte_secs"  "u64" "30"  "✔" "range:1:300"  "1..300"           "Первый внутренний байт после OPEN"
_catalog "web.timeouts" "long_poll_secs"          "u64" "25"  "✔" "range:1:3600" "таймауты nginx должны быть выше" "Максимальная длительность пустого long poll"
_catalog "web.timeouts" "bridge_request_secs"     "u64" "10"  "✔" "range:1:60"   "1..60"            "Дедлайн одной HTTP-попытки bridge"
_catalog "web.timeouts" "bridge_retry_secs"       "u64" "90"  "✔" "range:1:300"  "не меньше bridge_request_secs" "Окно повторов bridge целиком"
_catalog "web.timeouts" "carrier_probe_coalesce_ms" "u64" "0" "✔" "range:0:10"   "миллисекунды, 0..10" "Ожидание DATA после OPEN перед пробой"
_catalog "web.timeouts" "lane_open_wait_secs"     "u64" "2"   "✔" "range:1:3600" "не больше long_poll_secs" "Ожидание downlink, обогнавшего свой OPEN"
_catalog "web.timeouts" "carrier_health_secs"     "u64" "30"  "✔" "range:1:3600" "1..3600"          "Наблюдение после commit до записи в обучение"
_catalog "web.timeouts" "websocket_upgrade_secs"  "u64" "5"   "✔" "range:1:60"   "1..60"            "Ожидание превращения Upgrade в WebSocket"
_catalog "web.timeouts" "websocket_open_secs"     "u64" "15"  "✔" "range:1:300"  "1..300"           "Первое carrier-сообщение после Upgrade"
_catalog "web.timeouts" "websocket_write_secs"    "u64" "30"  "✔" "range:1:3600" "1..3600"          "Ожидание одной операции записи WebSocket"
_catalog "web.timeouts" "websocket_eviction_secs" "u64" "1"   "✔" "range:1:3600" "1..3600"          "Отсрочка вытесняемому WebSocket на освобождение"
_catalog "web.timeouts" "carrier_learning_secs"   "u64" "600" "✔" "range:2:86400" "2..86400"        "Срок двух окон обучения carrier"
_catalog "web.timeouts" "websocket_backpressure_secs" "u64" "30" "✔" "range:1:3600" "1..3600"       "Ожидание прогресса при заполненных очередях"
_catalog "web.timeouts" "bootstrap_lifetime_secs" "u64" "120" "✔" "range:1:3600" "1..3600"          "Срок жизни неиспользованного bootstrap"
_catalog "web.timeouts" "reconnect_grace_secs"    "u64" "120" "✔" "range:1:3600" "1..3600"          "Неактивность carrier до закрытия сессии"
_catalog "web.timeouts" "http_idle_secs"          "u64" "75"  "✔" "range:1:3600" "больше самого долгого запроса" "Idle keep-alive HTTP-соединения WEB"
_catalog "web.timeouts" "shutdown_secs"           "u64" "15"  "✔" "range:1:3600" "1..3600"          "Дедлайн корректного завершения WEB"
_catalog "web.timeouts" "decoy_header_secs"       "u64" "30"  "✔" "range:1:3600" "1..3600"          "Дедлайн ответа HTTP-заглушки"

# ── web ───────────────────────────────────────────────────────
# enabled и carrier сюда не входят: ими владеет mtproxyl web.
_catalog "web" "carrier_learning"             "bool"  "true"     "✔" "bool"                              "true/false"        "Обучение carrier по успешным сессиям (нужен carriers)"
_catalog "web" "carrier_negotiation_aggressiveness" "enum" "conservative" "✔" "enum:conservative,balanced,aggressive" "conservative/balanced/aggressive" "Насколько рано обучение доверяет выборке"
_catalog "web" "carriers"                     "carrier_list" "false" "✔" "custom:_validate_web_carriers" "false или список через запятую" "Порядок перебора carrier при автосогласовании"
_catalog "web" "carrier_method"               "enum"  "post"     "✔" "enum:post,put"                     "post/put"          "HTTP-метод carrier в bridge-странице; put — переиспользование соединений в WebKitGTK (telemt 3.5.12+)"
_catalog "web" "conveyor"                     "bool"  "true"     "✔" "bool"                              "true/false"        "Конвейер HTTP-запросов uplink для новых WEB-сессий (telemt 3.5.13+)"
_catalog "web" "allow_wildcard_hosts"         "bool"  "false"    "✘" "bool"                              "true/false; нужен перезапуск" "Разрешить *.example.org и * в WEB_HOSTS (telemt 3.5.15+); TLS и frontend должны принимать эти имена"
_catalog "web" "decoy_fasttrack_mode" "enum" "off" "✘" "enum:off,shadow,enforce" "off/shadow/enforce" "Ускоренная обработка запросов к корню сайта"
_catalog "web" "http_connection_capacity_action" "enum" "drop" "✔" "enum:drop,wait,respond" "drop/wait/respond" "При перегрузке HTTP закрыть соединение, подождать или отправить ответ"
_catalog "web.timeouts" "decoy_resolve_secs"   "u64"   "5"        "✔" "range:1:3600"                      "1..3600 секунд"    "DNS-таймаут одной пары имя/порт origin при resolve=startup (telemt 3.5.14+)"
_catalog "web.timeouts" "bridge_recovery_secs" "u64" "15" "✔" "range:1:60" "1..60" "Время восстановления WEB-соединения, секунды"
_catalog "web.timeouts" "carrier_negotiation_deadlines_secs" "u64[]" "3,5,8,12" "✔" "typed:deadlines" "четыре возрастающих числа через запятую" "Сроки попыток согласования транспорта от начала подключения, секунды"
_catalog "web.timeouts" "http_overload_timeout_ms" "u64" "250" "✔" "range:1:60000" "1..60000" "Ожидание свободного места или записи ответа при перегрузке, мс"

# telemt 3.5.15: лимиты wildcard принадлежат процессу.
_catalog "web.limits.wildcard" "max_rules"                "usize" "32"      "✘" "range:1:65536"      "положительное число" "Максимум суффиксных селекторов и catch-all"
_catalog "web.limits.wildcard" "max_profiles_per_request" "usize" "256"     "✘" "range:1:65536"      "не больше cold_hmac_burst" "Максимум профилей для холодного запроса wildcard"
_catalog "web.limits.wildcard" "cache_hosts"              "usize" "256"     "✘" "range:0:1048576"    "0 — без хранения"  "Размер положительного кэша доменов wildcard"
_catalog "web.limits.wildcard" "cache_bytes"              "usize" "8388608" "✘" "range:1:4294967296" "байты"             "Бюджет памяти кэша wildcard, включая вытесненные записи в работе"
_catalog "web.limits.wildcard" "cold_hmac_per_minute"     "u32"   "1000000" "✘" "range:1:4294967295" "вычисления в минуту" "Устойчивый бюджет холодных HMAC для wildcard"
_catalog "web.limits.wildcard" "cold_hmac_burst"          "u32"   "65536"   "✘" "range:1:4294967295" "не меньше max_profiles_per_request" "Допустимый всплеск холодных HMAC"

# telemt 3.5.16: политика фиксируется при выдаче новой bridge-страницы.
_catalog "web.retry_jitter" "enabled"      "bool" "false"   "✔" "bool"                    "true/false"       "Добавочная случайная задержка HTTP-повторов WEB; успешный трафик не задерживается"
_catalog "web.retry_jitter" "min_ms"       "u32"  "0"       "✔" "range:0:30000"           "не больше max_ms" "Минимальная добавка к паузе HTTP-повтора, мс"
_catalog "web.retry_jitter" "max_ms"       "u32"  "250"     "✔" "range:0:30000"           "не меньше min_ms" "Максимальная добавка к паузе HTTP-повтора, мс"
_catalog "web.retry_jitter" "distribution" "enum" "uniform" "✔" "enum:uniform,triangular" "uniform/triangular" "Равномерное или треугольное распределение задержки"
_catalog "web.retry_jitter" "peak_ms"      "u32"  ""        "✔" "range:0:30000"           "только triangular; по умолчанию середина" "Пик треугольного распределения внутри min_ms..max_ms"
_catalog "access" "user_quota_periods" "quota_periods" "{}" "✘" "custom:_validate_quota_periods" '{"alice":"monthly"}' "Периодические квоты telemt 3.5.15+: daily, weekly, monthly; границы UTC, нужна положительная квота; checkpoint хранится на сервере, применение через перезапуск"

# ── web.debug ─────────────────────────────────────────────────
_catalog "web.debug" "capture_lifecycle"      "bool"  "true"     "✔" "bool"                              "true/false"        "Записывать события bridge, сессий и потоков"
_catalog "web.debug" "decoy_body_prefix_bytes" "usize" "4096"    "✔" "range:0:1048576"                   "0..1048576"        "Префикс тела заглушки, сохраняемый в prefix и full"
_catalog "web.debug" "capture_headers"        "bool"  "true"     "✔" "bool"                              "true/false"        "Сохранять имена заголовков без учётных данных"
_catalog "web.debug" "capture_timings"        "bool"  "true"     "✔" "bool"                              "true/false"        "Сохранять тайминги обработки"
_catalog "web.debug" "capture_frames"         "bool"  "true"     "✔" "bool"                              "true/false"        "Разбирать carrier body на frames"
_catalog "web.debug" "body_capture"           "enum"  "metadata" "✔" "enum:off,metadata,prefix,full"     "off/metadata/prefix/full" "Что сохранять от тел запросов и ответов"
_catalog "web.debug" "body_prefix_bytes"      "usize" "4096"     "✔" "range:0:1048576"                   "0..1048576"        "Префикс тела, сохраняемый в режиме prefix"
_catalog "web.debug" "default_window_secs"    "u64"   "180"      "✔" "range:1:86400"                     "1..86400"          "Окно наблюдения /web-status по умолчанию"
_catalog "web.debug" "max_window_secs"        "u64"   "3600"     "✔" "range:1:86400"                     "1..86400"          "Максимальное окно наблюдения /web-status"

# ── server.conntrack_control ──────────────────────────────────
_catalog "server.conntrack_control" "inline_conntrack_control" "bool"  "false"     "✘" "bool"                          "true/false"                      "Главный переключатель conntrack-control (до telemt 3.5.12 включён по умолчанию)"
_catalog "server.conntrack_control" "mode"                     "enum"  "tracked"   "✘" "enum:tracked,notrack,hybrid"   "tracked/notrack/hybrid"          "Режим conntrack"
_catalog "server.conntrack_control" "backend"                  "enum"  "auto"      "✘" "enum:auto,nftables,iptables"   "auto/nftables/iptables"          "Backend для notrack-правил"
_catalog "server.conntrack_control" "profile"                  "enum"  "balanced"  "✘" "enum:conservative,balanced,aggressive" "conservative/balanced/aggressive" "Профиль давления conntrack"
_catalog "server.conntrack_control" "pressure_high_watermark_pct" "u8" "85"        "✘" "range:1:100"                  "1..100"                          "Порог входа в pressure mode (%)"
_catalog "server.conntrack_control" "pressure_low_watermark_pct"  "u8" "70"        "✘" "range:1:99"                   "1..99 < high"                    "Порог выхода из pressure mode (%)"
_catalog "server.conntrack_control" "delete_budget_per_sec"    "u64"   "4096"      "✘" "range:1:1000000"              "1..1000000"                      "Макс. удалений conntrack в секунду"
_catalog "server.conntrack_control" "hybrid_listener_ips" "string[]" "" "✘" "typed:ips" "IPv4 или IPv6 через запятую" "Адреса слушателей для гибридного режима conntrack"

# ── server.api ────────────────────────────────────────────────
_catalog "server.api" "enabled"                   "bool"   "true"         "✘" "bool"                          "true/false"                         "Включить REST API"
_catalog "server.api" "listen"                    "string" "0.0.0.0:9091" "✘" "custom:_validate_ipport"       "IP:PORT"                            "Адрес биндинга API"
_catalog "server.api" "whitelist"                 "string[]" "127.0.0.0/8" "✘" "custom:_validate_cidr_list"  "127.0.0.1/32,::1/128"               "CIDR, которым разрешён доступ к API"
_catalog "server.api" "auth_header"               "string" ""             "✘" "any"                           "Bearer TOKEN или пусто"             "Ожидаемый Authorization заголовок"
_catalog "server.api" "request_body_limit_bytes"  "usize"  "65536"        "✘" "range:1:104857600"             "байты > 0"                          "Макс. размер тела HTTP-запроса"
_catalog "server.api" "minimal_runtime_enabled"   "bool"   "true"         "✘" "bool"                          "true/false"                         "Включить minimal runtime snapshot"
_catalog "server.api" "minimal_runtime_cache_ttl_ms" "u64" "1000"         "✘" "range:0:60000"                 "0 = без кэша"                       "TTL minimal runtime snapshot"
_catalog "server.api" "runtime_edge_enabled"      "bool"   "false"        "✘" "bool"                          "true/false"                         "Включить runtime edge endpoint"
_catalog "server.api" "runtime_edge_cache_ttl_ms" "u64"    "1000"         "✘" "range:0:60000"                 "миллисекунды"                       "TTL кэша runtime edge payload"
_catalog "server.api" "runtime_edge_top_n"        "usize"  "10"           "✘" "range:1:1000"                  "1..1000"                            "Top-N для edge-рейтинга"
_catalog "server.api" "runtime_edge_events_capacity" "usize" "256"        "✘" "range:16:4096"                 "16..4096"                           "Ёмкость кольцевого буфера edge-событий"
_catalog "server.api" "read_only"                 "bool"   "false"        "✘" "bool"                          "true/false"                         "Режим только чтение для API"
_catalog "server.api" "gray_action"               "enum"   "drop"         "✘" "enum:drop,api,200"             "drop/api/200"                       "Политика API в ограниченных состояниях"

# ── timeouts ──────────────────────────────────────────────────
_catalog "timeouts" "client_first_byte_idle_secs"               "u64" "300"  "✘" "range:0:86400"  "0 = отключено"                      "Макс. ожидание первого байта от клиента"
_catalog "timeouts" "client_handshake"                           "u64" "30"   "✘" "range:1:3600"   "секунды > 0"                        "Таймаут начального handshake клиента"
_catalog "timeouts" "relay_idle_policy_v2_enabled"               "bool" "true" "✘" "bool"          "true/false"                         "Политика простоя клиента v2"
_catalog "timeouts" "relay_client_idle_soft_secs"                "u64" "120"  "✘" "range:1:86400"  "секунды > 0"                        "Мягкий порог простоя клиента в relay"
_catalog "timeouts" "relay_client_idle_hard_secs"                "u64" "360"  "✘" "range:1:86400"  "секунды >= soft"                    "Жёсткий порог простоя клиента в relay"
_catalog "timeouts" "relay_idle_grace_after_downstream_activity_secs" "u64" "30" "✘" "range:0:86400" "секунды"                          "Дополнительная отсрочка простоя после downstream активности"
_catalog "timeouts" "client_keepalive"                           "u64" "15"   "✘" "range:0:86400"  "секунды"                            "Таймаут keepalive клиента"
_catalog "timeouts" "client_ack"                                 "u64" "90"   "✘" "range:0:86400"  "секунды"                            "Таймаут ACK от клиента"
_catalog "timeouts" "me_one_retry"                               "u8"  "12"   "✘" "range:0:255"    "0..255"                             "Лимит быстрых попыток reconnect для DC с одним endpoint"
_catalog "timeouts" "me_one_timeout_ms"                          "u64" "1200" "✘" "range:1:60000"  "миллисекунды"                       "Таймаут одной быстрой попытки reconnect"

# ── censorship ────────────────────────────────────────────────
_catalog "censorship" "tls_domain"                      "string" "petrovich.ru" "✘" "custom:_validate_tls_domain"         "домен (без пробелов и /)"           "Основной FakeTLS домен"
_catalog "censorship" "tls_domains"                     "string[]" "[]"         "✘" "custom:_validate_domain_list"        "домен1,домен2,домен3"               "Дополнительные TLS-домены для поддержки старых ссылок и нескольких ee-ссылок"
_catalog "censorship" "unknown_sni_action"              "enum"   "drop"         "✘" "enum:drop,mask,accept,reject_handshake" "drop/mask/accept/reject_handshake" "Действие при неизвестном SNI"
_catalog "censorship" "mask"                            "bool"   "true"         "✘" "bool"                                "true/false"                         "Включить маскировку трафика"
_catalog "censorship" "mask_host"                       "string" ""             "✘" "any"                                 "хост или пусто"                     "Хост mask-бэкенда (по умолчанию = tls_domain)"
_catalog "censorship" "mask_port"                       "u16"    "443"          "✘" "range:1:65535"                       "1..65535"                           "Порт mask-бэкенда"
_catalog "censorship" "mask_unix_sock"                  "string" ""             "✘" "any"                                 "путь к unix-сокету"                 "Unix-сокет mask-бэкенда (взаимоисключает mask_host)"
_catalog "censorship" "fake_cert_len"                   "usize"  "2048"         "✘" "range:512:65536"                     "512..65536"                         "Длина синтетического cert payload"
_catalog "censorship" "tls_emulation"                   "bool"   "true"         "✘" "bool"                                "true/false"                         "Эмуляция TLS из кэшированных реальных сайтов"
_catalog "censorship" "tls_fetch_scope"                  "string" ""             "✘" "any"                                 "имя области или пусто"              "Область upstream для загрузки TLS-метаданных (пусто — общий маршрут)"
_catalog "censorship" "tls_front_dir"                   "string" "tlsfront"     "✘" "nonempty"                            "путь"                               "Директория кэша TLS-front"
_catalog "censorship" "server_hello_delay_min_ms"       "u64"    "0"            "✘" "range:0:30000"                       "миллисекунды"                       "Мин. задержка ServerHello"
_catalog "censorship" "server_hello_delay_max_ms"       "u64"    "0"            "✘" "range:0:30000"                       "миллисекунды < handshake*1000"      "Макс. задержка ServerHello"
_catalog "censorship" "tls_new_session_tickets"         "u8"     "0"            "✘" "range:0:255"                         "0..255"                             "Кол-во NewSessionTicket после handshake"
_catalog "censorship" "tls_full_cert_ttl_secs"          "u64"    "90"           "✘" "range:0:86400"                       "секунды"                            "TTL отправки полного cert payload"
_catalog "censorship" "serverhello_compact"             "bool"   "false"        "✘" "bool"                                "true/false"                         "Компактный ServerHello профиль"
_catalog "censorship" "alpn_enforce"                    "bool"   "true"         "✘" "bool"                                "true/false"                         "Принудительный ALPN по предпочтениям клиента"
_catalog "censorship" "mask_proxy_protocol"             "u8"     "0"            "✘" "range:0:2"                           "0 = откл, 1 = v1, 2 = v2"          "PROXY protocol к mask-бэкенду"
_catalog "censorship" "mask_shape_hardening"            "bool"   "true"         "✘" "bool"                                "true/false"                         "Усиление shape-channel маскировки"
_catalog "censorship" "mask_shape_hardening_aggressive_mode" "bool" "false"     "✘" "bool"                                "true/false"                         "Агрессивный режим shape-hardening"
_catalog "censorship" "mask_shape_bucket_floor_bytes"   "usize"  "512"          "✘" "range:1:67108864"                    "байты > 0"                          "Мин. размер группы данных при shape-hardening"
_catalog "censorship" "mask_shape_bucket_cap_bytes"     "usize"  "4096"         "✘" "range:1:67108864"                    "байты >= floor"                     "Макс. размер группы данных при shape-hardening"
_catalog "censorship" "mask_shape_above_cap_blur"       "bool"   "false"        "✘" "bool"                                "true/false"                         "Добавлять random-bytes к данным выше cap"
_catalog "censorship" "mask_shape_above_cap_blur_max_bytes" "usize" "512"       "✘" "range:1:1048576"                     "1..1048576"                         "Макс. доп. байт при above-cap blur"
_catalog "censorship" "mask_relay_max_bytes"            "usize"  "5242880"      "✘" "range:1:67108864"                    "байты > 0"                          "Макс. байт на fallback-маскировке (per direction)"
_catalog "censorship" "mask_relay_timeout_ms"           "u64"    "60000"        "✘" "range:1:3600000"                     "миллисекунды >= idle_timeout"       "Жёсткий лимит времени fallback-маскировки"
_catalog "censorship" "mask_relay_idle_timeout_ms"      "u64"    "5000"         "✘" "range:1:3600000"                     "миллисекунды <= relay_timeout"      "Idle-таймаут в маскирующем прокси"
_catalog "censorship" "mask_classifier_prefetch_timeout_ms" "u64" "5"          "✘" "range:5:50"                          "5..50"                              "Таймаут prefetch первых данных при маскировке"
_catalog "censorship" "mask_timing_normalization_enabled"   "bool" "false"      "✘" "bool"                                "true/false"                         "Нормализация таймингов маскировки"
_catalog "censorship" "mask_timing_normalization_floor_ms"  "u64"  "0"         "✘" "range:0:60000"                       "миллисекунды"                       "Нижняя граница нормализации таймингов"
_catalog "censorship" "mask_timing_normalization_ceiling_ms" "u64" "0"         "✘" "range:0:60000"                       "миллисекунды >= floor"              "Верхняя граница нормализации таймингов"
_catalog "censorship" "mask_dynamic" "bool" "true" "✘" "bool" "true/false" "Выбор адреса маскировки по SNI, когда не задан явный адрес"
_catalog "censorship" "exclusive_mask" "string" "" "✘" "typed:mask" "example.org@127.0.0.1:8443" "Отдельные адреса маскировки для доменов SNI через запятую"

# ── censorship.tls_fetch ──────────────────────────────────────
_catalog "censorship.tls_fetch" "strict_route"            "bool" "true"  "✘" "bool"           "true/false"         "Завершать TLS-запрос с ошибкой если upstream недоступен"
_catalog "censorship.tls_fetch" "attempt_timeout_ms"      "u64"  "5000"  "✘" "range:1:60000"  "миллисекунды > 0"   "Таймаут одной попытки получения TLS-профиля"
_catalog "censorship.tls_fetch" "total_budget_ms"         "u64"  "15000" "✘" "range:1:300000" "миллисекунды > 0"   "Общий бюджет на все попытки получения TLS-данных"
_catalog "censorship.tls_fetch" "grease_enabled"          "bool" "false" "✘" "bool"           "true/false"         "GREASE-значения в ClientHello"
_catalog "censorship.tls_fetch" "deterministic"           "bool" "false" "✘" "bool"           "true/false"         "Детерминированная случайность ClientHello (для отладки)"
_catalog "censorship.tls_fetch" "profile_cache_ttl_secs"  "u64"  "600"  "✘" "range:0:86400"  "0 = без кэша"       "TTL кэша победившего TLS-профиля"
_catalog "censorship.tls_fetch" "profiles" "string[]" "modern_chrome_like,modern_firefox_like,compat_tls12,legacy_minimal" "✘" "typed:profiles" "имена профилей через запятую" "Порядок профилей ClientHello для получения данных TLS"

# ── access ────────────────────────────────────────────────────
_catalog "access" "user_max_tcp_conns_global_each"   "usize" "0"              "✔" "range:0:1000000"            "0 = отключено"              "Глобальный лимит TCP соединений на пользователя"
_catalog "access" "user_max_unique_ips_global_each"  "usize" "0"              "✔" "range:0:1000000"            "0 = отключено"              "Глобальный лимит уникальных IP на пользователя"
_catalog "access" "user_max_unique_ips_mode"         "enum"  "active_window"  "✔" "enum:active_window,time_window,combined" "active_window/time_window/combined" "Режим учёта уникальных IP"
_catalog "access" "user_max_unique_ips_window_secs"  "u64"   "30"             "✔" "range:1:86400"              "секунды > 0"                "Размер временного окна уникальных IP"
_catalog "access" "replay_check_len"                 "usize" "65536"          "✘" "range:0:10000000"           "0 = отключено"              "Кол-во запоминаемых сообщений для защиты от replay"
_catalog "access" "replay_window_secs"               "u64"   "120"            "✘" "range:0:86400"              "секунды"                    "Окно памяти replay-защиты"
_catalog "access" "ignore_time_skew"                 "bool"  "false"          "✘" "bool"                       "true/false"                 "Отключить проверку временного смещения для replay"
_catalog "access" "user_source_deny" "string" "" "✘" "typed:deny" "alice@192.0.2.0/24" "Запрещённые сети для пользователей. Для нескольких сетей повторите имя через запятую"
_catalog "access" "cidr_rate_limits" "string" "" "✔" "typed:rates" "192.0.2.0/24@1000:2000" "Лимиты по сети через запятую, отправка и приём в байтах/с"

# ── logging ───────────────────────────────────────────────────
_catalog "logging" "destination"      "enum"   "stderr" "✘" "enum:stderr,syslog,file"      "stderr/syslog/file"         "Назначение runtime-логов"
_catalog "logging" "path"             "string" ""       "✘" "nonempty"                     "путь к файлу"               "Путь к лог-файлу (обязателен при destination=file)"
_catalog "logging" "rotation"         "enum"   "never"  "✘" "enum:never,minutely,hourly,daily,weekly" "never/minutely/hourly/daily/weekly" "Интервал time-based rotation"
_catalog "logging" "max_size_bytes"   "u64"    "0"      "✘" "range:0:1099511627776"       "0 = отключено"              "Ротация по размеру"
_catalog "logging" "max_files"        "usize"  "0"      "✘" "range:0:1000000"             "0 = отключено"              "Максимум файлов логов"
_catalog "logging" "max_age_secs"     "u64"    "0"      "✘" "range:0:315360000"           "0 = отключено"              "Максимальный возраст файлов логов"

# ── server.listeners ──────────────────────────────────────────
_catalog "server.listeners" "ip"                          "string" ""      "✘" "any"                                  "IPv4/IPv6-адрес"                    "Адрес для listener'а (обязательный)"
_catalog "server.listeners" "port"                        "u16"    ""      "✘" "range:1:65535"                        "1..65535 или пусто = server.port"   "TCP-порт для listener'а (если не задан — server.port)"
_catalog "server.listeners" "client_mss"                  "string" ""      "✘" "custom:_validate_client_mss"          "extreme-low/tspu/2in8/88..4096"     "Per-listener MSS override (пусто = наследует [server].client_mss)"
_catalog "server.listeners" "synlimit"                    "string" "false" "✘" "custom:_validate_synlimit"            "false/iptables/nftables"            "Per-listener SYN limiter через netfilter (false = выкл)"
_catalog "server.listeners" "synlimit_seconds"            "u32"    "60"    "✘" "range:1:86400"                       "1..86400"                           "Generic SYN-fix token-bucket interval (секунды)"
_catalog "server.listeners" "synlimit_hitcount"           "u32"    "48"    "✘" "range:1:1000000"                     "1..1000000"                         "Generic SYN-fix token-bucket rate amount"
_catalog "server.listeners" "synlimit_burst"              "u32"    "24"    "✘" "range:1:100000"                      "1..100000"                          "Generic SYN-fix token-bucket burst size"
_catalog "server.listeners" "synlimit_ios_seconds"        "u32"    "1"     "✘" "range:1:86400"                       "1..86400"                           "iOS-like SYN classifier token-bucket interval (секунды)"
_catalog "server.listeners" "synlimit_ios_hitcount"       "u32"    "12"    "✘" "range:1:1000000"                     "1..1000000"                         "iOS-like SYN classifier token-bucket rate amount"
_catalog "server.listeners" "synlimit_ios_burst"          "u32"    "24"    "✘" "range:1:100000"                      "1..100000"                          "iOS-like SYN classifier token-bucket burst size"
_catalog "server.listeners" "synlimit_hashlimit_expire_ms" "u32"   "60000" "✘" "range:1:3600000"                     "1..3600000 мс"                      "Entry expiration для iptables hashlimit buckets (мс)"
_catalog "server.listeners" "synlimit_hashlimit_size"     "u32"    "32768" "✘" "range:1:1048576"                     "1..1048576"                         "Hash table size для iptables hashlimit buckets"
_catalog "server.listeners" "announce"                    "string" ""      "✘" "any"                                  "домен или IP"                       "Публичный адрес/домен для proxy-ссылок listener'а"
_catalog "server.listeners" "announce_ip"                 "string" ""      "✘" "any"                                  "IP-адрес (устарел, см. announce)"   "Устаревший — используйте announce"
_catalog "server.listeners" "proxy_protocol"              "bool"   ""      "✘" "bool"                                 "true/false или пусто = server.*"    "Override PROXY protocol для listener'а"
_catalog "server.listeners" "reuse_allow"                 "bool"   "false" "✘" "bool"                                 "true/false"                         "SO_REUSEPORT для совместного использования порта"
_catalog "server.listeners" "transport"                   "enum"   "mtproxy" "✘" "enum:mtproxy,web"                    "mtproxy/web"                        "Транспорт listener'а"
_catalog "server.listeners" "web_client_ip_source"        "enum"   "x_forwarded_for" "✘" "enum:x_forwarded_for"             "x_forwarded_for"                    "Источник IP WEB-клиента; применяется к WEB-listener'у"
_catalog "server.listeners" "web_trusted_proxy_cidrs"     "string[]" ""    "✘" "custom:_validate_web_trusted_proxy_cidrs" "127.0.0.1/32,10.0.0.5/32"       "Доверенные прямые nginx/HAProxy для WEB-listener'а; непусто, /0 запрещён"

# Дополнительные поля существующих маршрутов и профилей по имени.
_catalog "upstreams" "ipv4" "string" "" "✘" "typed:family" "имя@true или имя@false" "Разрешить IPv4 для выбранных маршрутов"
_catalog "upstreams" "ipv6" "string" "" "✘" "typed:family" "имя@true или имя@false" "Разрешить IPv6 для выбранных маршрутов"
_catalog "upstreams" "prefer" "string" "" "✘" "typed:prefer" "имя@4 или имя@6" "Предпочтительное семейство адресов Telegram для маршрута"
_catalog "upstreams" "bind_addresses" "string" "" "✘" "typed:bind_ips" "имя@192.0.2.1" "Локальные IP прямого маршрута. Для нескольких адресов повторите имя через запятую"
_catalog "upstreams" "bindtodevice" "string" "" "✘" "typed:device" "имя@eth0" "Привязка прямого маршрута к интерфейсу в Linux"
_catalog "web.vhosts.profiles" "max_sessions" "string" "" "✔" "typed:profile_limit" "alice@8,bob@12" "Предел сессий пользователя на каждом домене WEB"
_catalog "web.vhosts.profiles" "max_streams" "string" "" "✔" "typed:profile_limit" "alice@32,bob@64" "Предел потоков пользователя на каждом домене WEB"
_catalog "web.vhosts.profiles" "max_streams_per_session" "string" "" "✔" "typed:profile_limit" "alice@4,bob@8" "Предел потоков одной сессии пользователя WEB"

# Ключи до первой таблицы TOML.
_catalog "root" "default_dc" "u8" "" "✘" "range:1:5" "1..5" "Резервный DC для неизвестного номера"
_catalog "root" "dc_overrides" "string" "" "✘" "typed:dc" "203@192.0.2.1:443" "Адреса DC через запятую. Для нескольких адресов повторите номер DC"

# ── Список доступных секций для меню ─────────────────────────
_EXPERT_SECTIONS=(
    "general"
    "general.modes"
    "general.links"
    "general.telemetry"
    "network"
    "server"
    "server.listeners"
    "server.conntrack_control"
    "server.api"
    "timeouts"
    "censorship"
    "censorship.tls_fetch"
    "access"
    "logging"
    "web"
    "web.limits"
    "web.limits.wildcard"
    "web.timeouts"
    "web.retry_jitter"
    "web.debug"
    "root"
    "upstreams"
    "web.vhosts.profiles"
)

# ── Валидаторы ────────────────────────────────────────────────
# Один разбор для проверки ввода и формирования TOML. Массивы и таблицы
# собираются из проверенных значений, произвольный TOML не принимается.
_expert_typed_toml() {
    command -v python3 >/dev/null || { echo "Для проверки этого параметра нужен python3" >&2; return 1; }
    python3 -I - "$1" "$2" <<'PY'
import ipaddress as ip
import json
import re
import sys
from urllib.parse import urlsplit

kind, value = sys.argv[1:]
def check(ok, message):
    if not ok:
        sys.exit(message)

def number(s, low, high):
    check(re.fullmatch(r'[0-9]{1,19}', s) and low <= int(s) <= high, f'Нужно число от {low} до {high}')
    return int(s)

def address(s):
    try:
        return str(ip.ip_address(s))
    except ValueError:
        sys.exit('Ожидается IPv4 или IPv6')

def host(s):
    check(len(s) <= 253 and all(re.fullmatch(r'[A-Za-z0-9](?:[A-Za-z0-9-]{0,61}[A-Za-z0-9])?', p)
                                 for p in s.rstrip('.').split('.')), 'Некорректное имя узла')
    return s

def unbracket(s):
    if s.startswith('[') and s.endswith(']') and ':' in s:
        return s[1:-1]
    return s

def endpoint(s, numeric=False):
    name, _, port = s.rpartition(':')
    number(port, 1, 65535)
    if ':' in name:
        name = '[' + address(unbracket(name)) + ']'
    elif numeric:
        name = address(name)
    else:
        host(name)
    return name + ':' + port

def network(s):
    try:
        return str(ip.ip_network(s, strict=False))
    except ValueError:
        sys.exit('Недопустимый IP или префикс сети')

def label(s):
    check(re.fullmatch(r'[a-zA-Z0-9_-]{1,64}', s), 'Некорректное имя пользователя или маршрута')
    return s

def encode_map(items):
    result = {}
    templates = set()
    for item in items:
        key, sep, val = item.partition('@')
        check(sep and key and val, 'Нужны пары имя@значение через запятую')
        if kind == 'dc':
            key = str(number(key, 1, 2147483647))
            result.setdefault(key, []).append(endpoint(val, True))
            continue
        if kind == 'deny':
            result.setdefault(label(key), []).append(network(val))
            continue
        if kind == 'mask':
            key, val = host(key).lower(), endpoint(val)
        elif kind == 'rates':
            match = re.fullmatch(r'(?:\*|auto)([46]?)/([0-9]+)', key)
            if match:
                family, prefix = match.groups()
                bits = number(prefix, 0, 128 if family == '6' else 32)
                slots = {(family, bits)} if family else {('4', bits), ('6', bits*4)}
                check(not templates.intersection(slots), 'Повтор шаблона сети')
                templates.update(slots)
                key = '*' + family + '/' + str(bits)
            else:
                key = network(key)
            up, _, down = val.partition(':')
            up, down = (number(v, 0, 100000000000) for v in (up, down))
            check(up or down, 'Укажите хотя бы один ненулевой лимит')
            val = dict(up_bps=up, down_bps=down)
        else:
            label(key)
            if kind == 'bind_ips':
                result.setdefault(key, []).append(address(val))
                continue
            if kind == 'device':
                check(re.fullmatch(r'[a-zA-Z0-9_.-]{1,15}', val), 'Некорректный интерфейс')
            elif kind == 'family':
                check(val in ('true','false'), 'Укажите true или false')
                val = val == 'true'
            elif kind == 'prefer':
                check(val in ('4','6'), 'Укажите 4 или 6')
                val = int(val)
            elif kind == 'profile_limit':
                val = number(val, 1, 1048576)
            else:
                sys.exit('Неизвестный формат параметра')
        check(key not in result, 'Повтор ключа в списке')
        result[key] = val
    return result

def parse():
    check(value and re.fullmatch(r'[-A-Za-z0-9_.,:/@+*?\[\]=&~ ]+', value), 'Недопустимые символы или пустое значение')
    if kind == 'path':
        check(value.strip() and '..' not in value.split('/'), 'Нужен путь без ..')
        return value
    if kind == 'prefix':
        if value.lower() in ('full', 'server-hello'):
            return value.lower()
        return str(number(value, 1, 65535))
    if kind == 'writer':
        n = number(value, 16384, 268435456)
        check(n % 16384 == 0, 'Бюджет записи должен быть кратен 16384')
        return n
    if kind == 'relay':
        if value == '0':
            return 0
        n = number(value, 16777216, 2147483648)
        check(n % 4096 == 0, 'Бюджет буферов должен быть кратен 4096')
        return n
    items = [v.strip() for v in value.split(',')]
    check(all(items), 'Пустой элемент списка')
    if kind == 'deadlines':
        ns = [number(v, 1, 3600) for v in items]
        check(len(ns) == 4 and ns == sorted(set(ns)), 'Нужны четыре строго возрастающих срока в секундах')
        return ns
    if kind == 'links':
        if value in ('*', '@all'):
            return '*'
        if value in ('[]', '@none'):
            return []
        return [label(v) for v in items]
    if kind == 'endpoint':
        return endpoint(value)
    if kind == 'endpoints':
        return [endpoint(v) for v in items]
    if kind == 'hosts':
        return [address(v) if ':' in v else host(v) for v in items]
    if kind == 'ips':
        return [address(v) for v in items]
    if kind == 'profiles':
        profiles = {'modern_chrome_like', 'modern_firefox_like', 'compat_tls12', 'legacy_minimal'}
        check(set(items) <= profiles, 'Неизвестный профиль TLS')
        return items
    if kind == 'urls':
        for v in items:
            try:
                url = urlsplit(v)
                check(url.scheme in ('http','https') and url.hostname and not url.username
                      and ' ' not in v and url.port != 0, 'Нужен HTTP(S) URL без авторизации')
            except ValueError:
                sys.exit('Некорректный URL')
        return items
    if kind == 'dns':
        check(len(items) <= 4096, 'Не более 4096 записей DNS')
        for i, v in enumerate(items):
            parts = v.split(':', 2)
            check(len(parts) == 3, 'Нужен адрес в формате хост:порт:IP')
            name, port, addr = parts
            a = address(unbracket(addr))
            items[i] = f'{host(name)}:{number(port, 0, 65535)}:' + (f'[{a}]' if ':' in a else a)
        return items
    return encode_map(items)

def toml(v):
    if isinstance(v, dict):
        return '{ ' + ', '.join(json.dumps(k)+' = '+toml(x) for k,x in v.items()) + ' }'
    return json.dumps(v, ensure_ascii=False)

parsed = parse()
if kind in ('family','prefer','device','bind_ips','profile_limit'):
    for name, val in parsed.items():
        print(name, toml(val), sep='\t')
else:
    print(toml(parsed))
PY
}

_validate_bool() {
    [[ "$1" =~ ^(true|false)$ ]] || { echo "Допустимо: true или false"; return 1; }
}

_validate_range() {
    local val="$1" min="$2" max="$3"
    [[ "$val" =~ ^(0|[1-9][0-9]*)$ ]] || { echo "Нужно целое число без ведущих нулей"; return 1; }
    [ "$val" -ge "$min" ] && [ "$val" -le "$max" ] || { echo "Диапазон: ${min}..${max}"; return 1; }
}

_validate_url() {
    [[ "$1" =~ ^https?:// ]] || { echo "Должно начинаться с http:// или https://"; return 1; }
    case "$1" in
        *[[:space:]]*|*'"'*|*"'"*|*'\'*|*"|"*|*[[:cntrl:]]*)
            echo "URL содержит недопустимые символы"; return 1 ;;
    esac
}

_validate_ipv4() {
    if [[ "$1" =~ ^([0-9]{1,3}\.){3}[0-9]{1,3}$ ]]; then
        local IFS='.'; local -a o=($1)
        for _oc in "${o[@]}"; do
            [ "$_oc" -ge 0 ] && [ "$_oc" -le 255 ] || { echo "Некорректный IPv4"; return 1; }
        done
        return 0
    fi
    echo "Некорректный IPv4-адрес"; return 1
}

_validate_middle_proxy_nat_ip() {
    if [[ "$1" == *:* ]]; then
        command -v python3 >/dev/null || { echo "Для проверки IPv6 нужен python3"; return 1; }
        python3 -I -c 'import socket, sys; socket.inet_pton(socket.AF_INET6, sys.argv[1])' "$1" 2>/dev/null && return 0
    elif [[ ! "$1" =~ (^|\.)0[0-9] ]] && _validate_ipv4 "$1" >/dev/null; then
        return 0
    fi
    echo "Укажите IPv4 или IPv6 без порта и маски сети"
    return 1
}

_validate_ipport() {
    local _h="${1%:*}" _p="${1##*:}"
    [[ "$_p" =~ ^[0-9]+$ ]] && [ "$_p" -ge 1 ] && [ "$_p" -le 65535 ] || { echo "Формат: HOST:PORT (порт 1..65535)"; return 1; }
    [ -n "$_h" ] || { echo "Хост не может быть пустым"; return 1; }
    case "$_h" in
        *[[:space:]]*|*'"'*|*'\'*|*"|"*|*[[:cntrl:]]*) echo "Некорректный хост"; return 1 ;;
    esac
}

_validate_nonempty() {
    [ -n "$1" ] || { echo "Значение не может быть пустым"; return 1; }
    case "$1" in
        *"|"*|*[[:cntrl:]]*) echo "Значение содержит недопустимые символы"; return 1 ;;
    esac
}

# Список CIDR через запятую: 127.0.0.1/32,::1/128
# Тип string[]: скобки и кавычки добавляет применение override'а, готовый
# массив был бы закавычен целиком.
_validate_cidr_list() {
    local _v="$1"
    _v="${_v#"${_v%%[![:space:]]*}"}"; _v="${_v%"${_v##*[![:space:]]}"}"
    case "$_v" in
        \[*|*\]|*\"*) echo 'Без скобок и кавычек: 127.0.0.1/32,::1/128'; return 1 ;;
    esac
    local _inner="${_v//[[:space:]]/}"
    [ -z "$_inner" ] && return 0
    local _item
    IFS=',' read -ra _items <<< "$_inner"
    for _item in "${_items[@]}"; do
        [ -n "$_item" ] || { echo "Пустой элемент списка"; return 1; }
        # Адрес с обязательной длиной префикса: IPv4 или IPv6.
        local _addr="${_item%/*}" _len="${_item##*/}"
        [ "$_addr" = "$_item" ] && { echo "Нужна длина префикса: ${_item}/32"; return 1; }
        [[ "$_len" =~ ^[0-9]+$ ]] || { echo "Некорректная длина префикса: ${_item}"; return 1; }
        if [[ "$_addr" == *:* ]]; then
            [ "$_len" -le 128 ] || { echo "Для IPv6 префикс не больше 128: ${_item}"; return 1; }
            [[ "$_addr" =~ ^[0-9a-fA-F:]+$ ]] || { echo "Некорректный IPv6: ${_item}"; return 1; }
        else
            [ "$_len" -le 32 ] || { echo "Для IPv4 префикс не больше 32: ${_item}"; return 1; }
            _validate_ipv4 "$_addr" >/dev/null || { echo "Некорректный IPv4: ${_item}"; return 1; }
        fi
    done
    return 0
}

_validate_octal_perm() {
    [[ "$1" =~ ^0[0-7]{3}$ ]] || { echo "Формат: 0666, 0777, 0600 и т.д."; return 1; }
}

_validate_ad_tag() {
    [ -z "$1" ] && return 0
    [[ "$1" =~ ^[0-9a-fA-F]{32}$ ]] || { echo "Должно быть ровно 32 hex-символа или пустым"; return 1; }
}

_validate_client_mss() {
    case "$1" in
        ""|extreme-low|tspu|2in8) return 0 ;;
        *) [[ "$1" =~ ^[0-9]+$ ]] && [ "$1" -ge 88 ] && [ "$1" -le 4096 ] && return 0 ;;
    esac
    echo "Допустимо: extreme-low, tspu, 2in8 или число 88..4096"; return 1
}

# false — автосогласование выключено. Иначе непустой список без повторов.
_validate_web_carriers() {
    local _v="$1"
    [ "$_v" = "false" ] && return 0
    [ -n "$_v" ] || { echo "Допустимо: false или список carrier через запятую"; return 1; }
    local _c _seen=" "
    for _c in ${_v//,/ }; do
        case "$_c" in
            https|https-lanes|websocket|websocket-lanes) ;;
            *) echo "Неизвестный carrier: ${_c}"; return 1 ;;
        esac
        case "$_seen" in *" $_c "*) echo "Повтор carrier: ${_c}"; return 1 ;; esac
        _seen+="$_c "
    done
}

_validate_tls_domain() {
    [ -n "$1" ] || { echo "Домен не может быть пустым"; return 1; }
    [[ "$1" =~ [[:space:]] ]] && { echo "Домен не может содержать пробелы"; return 1; }
    [[ "$1" =~ / ]] && { echo "Домен не может содержать /"; return 1; }
    [[ "$1" =~ \. ]] || { echo "Домен должен содержать точку"; return 1; }
}

_validate_domain_list() {
    [ -z "$1" ] && { echo "Список доменов не может быть пустым"; return 1; }

    local oldIFS="$IFS"
    IFS=','
    read -ra _domains <<< "$1"
    IFS="$oldIFS"

    [ "${#_domains[@]}" -eq 0 ] && { echo "Не удалось разобрать список доменов"; return 1; }

    local _d
    for _d in "${_domains[@]}"; do
        # trim spaces
        _d="${_d#"${_d%%[![:space:]]*}"}"
        _d="${_d%"${_d##*[![:space:]]}"}"
        _validate_tls_domain "$_d" || return 1
    done

    return 0
}

_validate_synlimit() {
    case "$1" in
        false|iptables|nftables) return 0 ;;
    esac
    echo "Допустимо: false, iptables или nftables"; return 1
}

_validate_rpc_proxy_req() {
    [ "$1" = "0" ] && return 0
    [[ "$1" =~ ^[0-9]+$ ]] && [ "$1" -ge 10 ] && [ "$1" -le 300 ] && return 0
    echo "Допустимо: 0 или 10..300"; return 1
}

_validate_f32_0_1() {
    [[ "$1" =~ ^[0-9]*\.?[0-9]+$ ]] || { echo "Должно быть числом 0.0..1.0"; return 1; }
    awk -v v="$1" 'BEGIN{exit !(v >= 0.0 && v <= 1.0)}' || { echo "Диапазон: 0.0..1.0"; return 1; }
}

# Параметр вне каталога: проверить значение нечем, но форму сверяем — иначе
# запись поломает либо файл override'ов (разделитель «|»), либо сам TOML.
_expert_validate_raw() {
    local _sec="$1" _key="$2" _val="$3"
    [[ "$_sec" =~ ^[A-Za-z0-9_][A-Za-z0-9_.-]*$ ]] || {
        log_error "Секция: буквы, цифры, точка, дефис и подчёркивание"; return 1; }
    case "$_key" in
        *"|"*|*'"'*|*[[:space:]]*|"")
            log_error "Ключ не может быть пустым и содержать пробелы, кавычки или «|»"; return 1 ;;
    esac
    case "$_val" in
        *"|"*) log_error "Значение не может содержать «|» — это разделитель в файле override"; return 1 ;;
        *'"'*|*'\'*|*[[:cntrl:]]*) log_error "Значение не может содержать кавычки, «\\» или управляющие символы"; return 1 ;;
    esac
    return 0
}

# Главная функция валидации по типу из каталога
_expert_validate() {
    local validator="$1" value="$2"
    [ -z "$validator" ] && return 0

    case "$validator" in
        typed:*) _expert_typed_toml "${validator#typed:}" "$value" 2>&1 >/dev/null ;;
        bool)
            _validate_bool "$value" ;;
        range:*:*)
            local _min="${validator#range:}"; local _max="${_min#*:}"; _min="${_min%%:*}"
            _validate_range "$value" "$_min" "$_max" ;;
        enum:*)
            local _opts="${validator#enum:}"
            IFS=',' read -ra _arr <<< "$_opts"
            for _o in "${_arr[@]}"; do [ "$value" = "$_o" ] && return 0; done
            echo "Допустимые значения: ${_opts//,/ / }"; return 1 ;;
        url)            _validate_url "$value" ;;
        ipv4)           _validate_ipv4 "$value" ;;
        ipport)         _validate_ipport "$value" ;;
        path|nonempty)  _validate_nonempty "$value" ;;
        any)            return 0 ;;
        custom:*)
            local _func="${validator#custom:}"
            if declare -f "$_func" &>/dev/null; then
                "$_func" "$value"
            else
                log_warn "Валидатор '$_func' не найден, пропускаем"
                return 0
            fi ;;
        *) return 0 ;;
    esac
}

# Хотя бы один активный override без hot-reload — SIGHUP его не подхватит:
# конфиг на диске обновится, а в памяти работающего процесса останется старое
# значение до полного mtproxyl restart. Параметр вне каталога (--raw) тоже
# считаем таким: ручаться, что движок примет его на лету, нечем.
_expert_needs_restart() {
    [ -f "$EXPERT_OVERRIDES_FILE" ] || return 1
    local _s _k _v _entry
    while IFS='|' read -r _s _k _v; do
        [[ "$_s" =~ ^[[:space:]]*# ]] && continue
        [[ "$_s" =~ ^[[:space:]]*$ ]] && continue
        [ -z "$_k" ] && continue
        _entry=$(_expert_find "$_s" "$_k" 2>/dev/null)
        if [ -z "$_entry" ]; then
            return 0
        fi
        _expert_parse "$_entry"
        [ "$EXPERT_P_HOT" != "✔" ] && return 0
    done < "$EXPERT_OVERRIDES_FILE"
    return 1
}

# Поиск записи в каталоге
_expert_find() {
    local section="$1" key="$2"
    local _entry
    for _entry in "${_EXPERT_CATALOG[@]}"; do
        local _s="${_entry%%|*}"; local _rest="${_entry#*|}"
        local _k="${_rest%%|*}"
        if [ "$_s" = "$section" ] && [ "$_k" = "$key" ]; then
            echo "$_entry"; return 0
        fi
    done
    return 1
}

# Получить список ключей секции
_expert_keys_of_section() {
    local section="$1"
    for _entry in "${_EXPERT_CATALOG[@]}"; do
        local _s="${_entry%%|*}"; local _rest="${_entry#*|}"
        local _k="${_rest%%|*}"
        [ "$_s" = "$section" ] && echo "$_k"
    done
}

# Парсинг полей записи
_expert_parse() {
    local _e="$1"
    EXPERT_P_SECTION="${_e%%|*}";   _e="${_e#*|}"
    EXPERT_P_KEY="${_e%%|*}";       _e="${_e#*|}"
    EXPERT_P_TYPE="${_e%%|*}";      _e="${_e#*|}"
    EXPERT_P_DEFAULT="${_e%%|*}";   _e="${_e#*|}"
    EXPERT_P_HOT="${_e%%|*}";       _e="${_e#*|}"
    EXPERT_P_VALIDATOR="${_e%%|*}"; _e="${_e#*|}"
    EXPERT_P_HINT="${_e%%|*}";      _e="${_e#*|}"
    EXPERT_P_DESC="$_e"
}
