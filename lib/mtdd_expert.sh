#!/bin/bash
# MTProxyL — «Экспертные параметры» для движка mtdd.
# Каталог ключей JSON-конфига mtdd (умолчания и диапазоны — по парсеру mtdd
# dev 32eecf1, src/config.cpp) в той же форме, что каталог telemt: команды
# `mtproxyl expert …`, экран эксперта в меню и страница панели работают
# одинаково для обоих движков. Значения пишутся туда же, куда писал `tune`:
# в Manager — tune.json (конфиг собирает MTProxyL), у цели — её config.json.
#
# Формат: "section|key|type|default|hot_reload|validator|hint|description"
# hot_reload ✔ — применяется без обрыва клиентов (SIGHUP), ✘ — перезапуском.

declare -a _MTDD_CATALOG=(
"access|proxy_host|string|127.0.0.1|✘|custom:_mtdd_valid_text|числовой IPv4/IPv6|Адрес клиентского порта. Установщик ставит 0.0.0.0"
"access|proxy_port|u64|14443|✘|range:1:65535|1..65535|Клиентский порт"
"access|public_host|string|пусто|✘|custom:_mtdd_valid_text|IP или DNS-имя, не 0.0.0.0/::|Адрес в ссылках t.me/proxy и tg://"
"access|public_port|u64|proxy_port|✘|range:1:65535|1..65535|Порт в ссылках (например, снаружи 443 при локальном 14443 за NAT)"
"access|control_host|string|127.0.0.1|✘|custom:_mtdd_valid_text|числовой IP|Адрес API управления"
"access|control_port|u64|9090|✘|range:1:65535|1..65535, не пересекается с клиентским портом|Порт API"
"access|allow_remote_control|bool|false|✘|bool|По правилам конфигурации mtdd|true разрешает control_host вне loopback. Включайте только в защищённой сети или через туннель: API — HTTP без TLS"
"access|api_token_env|string|MTDD_API_TOKEN|✘|custom:_mtdd_valid_text|имя переменной [A-Za-z0-9_]|Переменная с admin-токеном (32–512 печатных символов без пробелов). Если переменная не задана или пуста, прокси стартует без API; заданное, но некорректное значение останавливает запуск"
"routing|tls_domain|string|— (обязателен с ee)|✘|custom:_mtdd_valid_text|DNS-имя|Домен FakeTLS: SNI в ссылках и сайт, который видит активная проба. Без ee в modes необязателен"
"routing|ad_tag|string|не задан|✘|custom:_mtdd_valid_text|32 hex, не все нули|Рекламный тег Telegram (спонсорский канал). Без него прокси работает без канала"
"clients|users_path|string|users.json|✘|custom:_mtdd_valid_text|путь|Хранилище пользователей и их политик. Установщик: /var/lib/mtdd/users.json"
"middle_proxy|me_config_path|string|не заданы|✘|custom:_mtdd_valid_text|пути, задаются вместе|Локальные метаданные ME вместо загрузки getProxyConfig по HTTPS"
"middle_proxy|me_secret_path|string|не заданы|✘|custom:_mtdd_valid_text|пути, задаются вместе|Локальные метаданные ME вместо загрузки getProxyConfig по HTTPS"
"buffers|workers|u64|0|✘|range:0:256|0..256|Число reactors; 0 — по числу доступных ядер с учётом бюджета памяти"
"buffers|max_connections|u64|без лимита|✘|range:1:1000000|1..1000000|Общий предел клиентских соединений"
"buffers|max_handshakes|u64|без лимита|✘|range:1:1000000|1..1000000|Общий предел одновременных рукопожатий"
"buffers|max_frame_bytes|u64|2097152 (2 МиБ)|✘|range:4096:16777216|4096..16 МиБ|Предел собираемого кадра"
"buffers|connection_queue_bytes|u64|262144 (256 КиБ)|✘|range:4096:16777216|4096..16 МиБ|Очередь одного соединения"
"buffers|global_buffer_bytes|u64|авто|✘|range:65536:68719476736|от минимума до 64 ГиБ|Бюджет буферов пересылки, делится поровну между reactors"
"timeouts|handshake_timeout_seconds|u64|15|✘|range:1:120|1..120|Тайм-аут рукопожатия"
"routing|client_clock_skew_seconds|u64|120|✘|range:0:86400|0..86400|Допустимое расхождение часов клиента по метке времени в ClientHello"
"timeouts|idle_timeout_seconds|u64|1800|✘|range:30:86400|30..86400|Тайм-аут простоя соединения. Соединение, которое прокси сам держит на паузе по лимиту скорости, простаивающим не считается"
"timeouts|shutdown_timeout_seconds|u64|10|✘|range:1:120|1..120|Предел плавного завершения reactor"
"routing|server_hello_delay_min_ms|u64|0, 0|✘|range:0:1000|0..1000, min ≤ max; max по умолчанию равен min|Ручная задержка ответа FakeTLS, случайно из [min, max] для каждого соединения"
"routing|server_hello_delay_max_ms|u64|0, 0|✘|range:0:1000|0..1000, min ≤ max; max по умолчанию равен min|Ручная задержка ответа FakeTLS, случайно из [min, max] для каждого соединения"
"routing|server_hello_delay_auto|bool|true|✘|bool|По правилам конфигурации mtdd|Автоматическая задержка по измерению настоящего сервера (если обе ручные границы равны 0)"
"routing|s2c_padding_max_bytes|u64|15|✘|range:0:15|0..15|Верхняя граница случайного паддинга padded-intermediate на ответах клиенту через Middle-End. DC Telegram сами кладут 0–15 байт на зашифрованные кадры, поэтому клиенты это принимают; 3 возвращает прежние 0–3. Direct-маршрут передаёт кадры DC без изменений"
"routing|hello_masking_timeout_ms|u64|5000|✘|range:0:60000|0..60000|При включённой маскировке ClientHello, не дочитанный за это время после accept (клиент молчит или прислал часть записи), уходит на настоящий сайт вместе с уже полученными байтами: дальше таймауты и закрытие — его, а не фиксированный handshake_timeout_seconds прокси, по которому пробу легко отличить. Telegram шлёт ClientHello сразу после подключения. 0 или значение не меньше handshake_timeout_seconds — выключено"
"routing|hello_hold_min_ms|u64|0|✘|range:0:5000|0..5000|Пауза в середине ClientHello средствами TCP flow control. Listener получает минимальный приёмный буфер, поэтому SYN-ACK объявляет окно ~1,1 КБ: первые байты ClientHello его заполняют, клиент видит нулевое окно и ждёт. Каждое соединение не читается случайное время из [min, max], затем буфер увеличивается, окно открывается, клиент досылает остаток. ClientHello, влезающий в первое окно (запись 517 байт), просто задерживается. Цена: у всех соединений window scale 0 (окно клиент→прокси не больше 64 КиБ, upload ≤ 64 КиБ за RTT) и нетипичное окно в SYN-ACK. Тайм-ауты рукопожатия и маскировки отсчитываются от конца паузы. max по умолчанию равен min; 0 — выключено. Несовместимо с proxy_protocol"
"routing|hello_hold_max_ms|u64|0|✘|range:0:5000|0..5000|Пауза в середине ClientHello средствами TCP flow control. Listener получает минимальный приёмный буфер, поэтому SYN-ACK объявляет окно ~1,1 КБ: первые байты ClientHello его заполняют, клиент видит нулевое окно и ждёт. Каждое соединение не читается случайное время из [min, max], затем буфер увеличивается, окно открывается, клиент досылает остаток. ClientHello, влезающий в первое окно (запись 517 байт), просто задерживается. Цена: у всех соединений window scale 0 (окно клиент→прокси не больше 64 КиБ, upload ≤ 64 КиБ за RTT) и нетипичное окно в SYN-ACK. Тайм-ауты рукопожатия и маскировки отсчитываются от конца паузы. max по умолчанию равен min; 0 — выключено. Несовместимо с proxy_protocol"
"routing|relay_max_age_min_seconds|u64|0, 0|✘|range:0:604800|0..604800, min ≤ max; max по умолчанию равен min|Срок жизни relay-сессии: каждая получает свой случайный срок из [min, max]. После него сессия закрывается (FIN), как только простоит relay_max_age_idle_seconds без трафика, без ожидаемого ответа и с пустыми очередями — загрузку не обрывает. Закрытия одного IP разнесены на 30–90 с, поэтому соединения устройства уходят по одному; клиент переподключается. Многочасовые TLS-сессии с пингами для HTTPS нетипичны. max 0 — выключено. Метрика: mtdd_relay_closes_total{reason=max_age}"
"routing|relay_max_age_max_seconds|u64|0, 0|✘|range:0:604800|0..604800, min ≤ max; max по умолчанию равен min|Срок жизни relay-сессии: каждая получает свой случайный срок из [min, max]. После него сессия закрывается (FIN), как только простоит relay_max_age_idle_seconds без трафика, без ожидаемого ответа и с пустыми очередями — загрузку не обрывает. Закрытия одного IP разнесены на 30–90 с, поэтому соединения устройства уходят по одному; клиент переподключается. Многочасовые TLS-сессии с пингами для HTTPS нетипичны. max 0 — выключено. Метрика: mtdd_relay_closes_total{reason=max_age}"
"routing|relay_max_age_idle_seconds|u64|5|✘|range:1:3600|1..3600|Сколько секунд тишины нужно сессии с истёкшим сроком, чтобы её закрыть"
"middle_proxy|metadata_refresh_seconds|u64|3600|✘|range:60:86400|60..86400|Интервал обновления метаданных ME"
"routing|fallback_host|string|127.0.0.1|✘|custom:_mtdd_valid_text|IP или DNS-имя, не 0.0.0.0/::|Фиксированная цель маскировки (вместе с fallback_port)"
"routing|fallback_port|u64|0|✘|range:0:65535|0..65535|Ненулевой порт фиксирует цель маскировки на fallback_host:fallback_port вместо SNI"
"routing|fallback_proxy_protocol|bool|false|✘|bool|только при ненулевом fallback_port|Начинать каждое соединение маскировки к фиксированной цели заголовком PROXY v2 с адресом клиента: локальный сайт (например, TLS-фронт WEB-прокси с listener_wrappers { proxy_protocol } в Caddy) видит настоящие адреса. Цель обязана ждать заголовок"
"routing|masking|bool|true|✘|bool|По правилам конфигурации mtdd|Релеить неаутентифицированные ClientHello на настоящий сайт"
"clients|unique_ip_stats_path|string|не задан|✘|custom:_mtdd_valid_text|путь, отдельный файл|Контрольные точки HLL для статистики уникальных IP"
"clients|usage_state_path|string|не задан|✘|custom:_mtdd_valid_text|путь, отдельный файл|Израсходованная квота пользователей. Без него расход живёт в памяти и обнуляется при перезапуске. Установщик: /var/lib/mtdd/usage.json"
"middle_proxy|direct_fallback_enabled|bool|false|✘|bool|По правилам конфигурации mtdd|Включает маршрут Direct для DC из direct_fallback_dcs"
"middle_proxy|direct_fallback_dcs|list|[]|✘|custom:_mtdd_valid_dcs|signed DC ±1..5 без повторов (без 203/CDN)|DC, которые идут напрямую к официальным адресам Telegram. Рекламный тег по этому маршруту не передаётся"
"middle_proxy|me_connections_per_dc|u64|16|✔|range:1:24|1..24|Максимум активных ME writers на signed DC **в каждом reactor**. Это потолок, а не число соединений. Перечитывается по SIGHUP"
"middle_proxy|me_clients_per_writer|u64|400|✔|range:1:1000000|1..1000000|Порог клиентов на writer для роста пула (не жёсткий лимит). Перечитывается по SIGHUP"
"timeouts|client_keepalive_seconds|u64|60|✘|range:0:7200|0..7200|TCP keepalive клиентских сокетов: пробы после этой паузы; 0 выключает"
"timeouts|client_ack_timeout_seconds|u32|90|✘|custom:_mtdd_valid_ack_timeout|0 или 10..3600|TCP_USER_TIMEOUT: сброс клиента, не подтверждающего данные; 0 — значение ядра"
"media|media_user_rate_kbps|u64|0|✔|range:0:100000000|0–100000000 кбит/с, 0 — выкл|Скачивание медиа на пользователя (устаревший; используйте shaping.media_download или «Медиа-лимиты mtdd»)"
"media|media_total_rate_kbps|u64|0|✔|range:0:100000000|0–100000000 кбит/с, 0 — выкл|Скачивание медиа на весь сервер (устаревший; используйте shaping.media_download или «Медиа-лимиты mtdd»)"
"clients|device_window_seconds|u64|900|✘|range:60:86400|60..86400|Сколько ключ устройства без соединений ещё числится в счётчике устройств (никого не блокирует)"
"suspects|watch_ips|list|[]|✘|custom:_mtdd_valid_addrs|до 64 IP или CIDR|Подробный журнал каждого этапа соединений с этих адресов (mtdd watch:)"
"suspects|suspects|bool|false|✘|bool|По правилам конфигурации mtdd|Учёт подозрительных адресов (GET /v1/suspects)"
"suspects|fingerprint|bool|false|✘|bool|По правилам конфигурации mtdd|Снимать SYN (TCP_SAVE_SYN) и разбирать ClientHello, чтобы определить платформу устройства (Android, Apple, Windows, Linux); без него платформа Undefined"
"buffers|cpu_affinity|bool|true|✘|bool|По правилам конфигурации mtdd|Закрепить reactor *i* за *i*-м доступным ядром, если reactors не больше ядер"
"suspects|suspect_watch_score|u64|60|✘|range:0:100|0..100|Счёт, с которого адрес получает журнал как у watch_ips; 0 — никогда"
"suspects|suspect_ban_score|u64|0|✘|range:0:100|0..100|Счёт теневого бана: соединения с верным секретом уходят в маскировку; 0 — выключено"
"suspects|suspect_ttl_hours|u64|168|✘|range:1:720|1..720|Через сколько часов без событий запись удаляется"
"access|api_read_token_env|string|пусто|✘|custom:_mtdd_valid_text|имя переменной, отличное от остальных|Переменная с read-токеном: только GET, без ссылок с секретами. Пусто — read-токена нет"
"access|control_allow|list|[]|✘|custom:_mtdd_valid_addrs|до 64 IP или CIDR|Кому разрешено обращаться к API. Пустой список — любому адресу с токеном"
"access|metrics_host|string|127.0.0.1|✘|custom:_mtdd_valid_text|числовой IP|Адрес отдельного слушателя /metrics"
"access|metrics_port|u64|9091|✘|range:0:65535|0..65535|Порт /metrics; 0 выключает слушатель"
"access|metrics_token_env|string|пусто|✘|custom:_mtdd_valid_text|имя переменной, отличное от остальных|Переменная с токеном для /metrics"
"access|metrics_allow|list|[127.0.0.0/8, ::1]|✘|custom:_mtdd_valid_addrs|до 64 IP или CIDR|Кому разрешено читать /metrics"
"clients|unique_ip_min_bytes|u64|1048576|✘|range:0:1099511627776|0..2⁴⁰|Сколько байт полезной нагрузки должно передать соединение, чтобы его IP считался «активным» уникальным. 0 — активен сразу после рукопожатия"
"access|proxy_protocol|bool|false|✘|bool|По правилам конфигурации mtdd|PROXY protocol v1/v2 (HAProxy) на клиентском порту, для доверенного фронта: SNI-роутера или балансировщика"
"access|proxy_protocol_allow|json|[127.0.0.0/8, ::1]|✘|custom:_mtdd_valid_json|до 64 IP или CIDR, непустой при proxy_protocol|С каких адресов принимается заголовок PROXY"
"routing|upstreams|json||✘|custom:_mtdd_valid_json|Формат mtdd|Маршруты исходящих соединений"
"routing|masking_scope|string|пусто|✘|custom:_mtdd_valid_text|1..32 символа [A-Za-z0-9_.-], такая область должна быть у одного из upstreams|Через какие апстримы идёт маскировка (аналог tls_fetch_scope у telemt); пусто — общая область"
"middle_proxy|me_nat_ip|string|пусто|✘|custom:_mtdd_valid_text|конкретный числовой IP|Адрес, с которого Telegram видит соединения к ME, если он не совпадает с адресом сокета (NAT, туннель с фиксированным выходом); аналог middle_proxy_nat_ip у telemt"
"middle_proxy|me_connections_per_dc_total|u64|0|✔|range:0:1024|0..1024|Предел ME writers на signed DC **для всего процесса**; 0 — без общего предела. Перечитывается по SIGHUP"
"middle_proxy|me_ipv6|string|auto|✘|enum:auto,on,off|auto, on, off|Использование IPv6-адресов ME из getProxyConfigV6"
"middle_proxy|me_config_v6_path|string|не задан|✘|custom:_mtdd_valid_text|путь; требует me_ipv6 не off|Локальный IPv6-список ME вместо загрузки"
"media|shaping|json||✔|custom:_mtdd_valid_json|Формат mtdd|Правила ограничения скачивания и отправки медиа"
"web|web|json||✘|custom:_mtdd_valid_json|Формат mtdd|Настройки WEB-шлюза"
"routing|modes|json|[ee], плюс web при web.enabled|✘|custom:_mtdd_valid_json|непустой список из ee, dd, web без повторов|Какие подключения принимает сервер. Если ключ задан, он же включает и выключает WEB: web.enabled тогда можно не писать, а противоречащее значение — ошибка"
"web|web.enabled|bool|false|✘|bool|По правилам конфигурации mtdd|Включить WEB-шлюз. С ключом modes его решает modes (web в списке)"
"web|web.listen|string|127.0.0.1:18080|✘|custom:_mtdd_valid_text|только loopback|Куда фронт шлёт HTTP"
"web|web.trusted_proxies|json|[127.0.0.1/32, ::1/128]|✘|custom:_mtdd_valid_json|до 64 IP/CIDR|От кого принимать X-Forwarded-For (ровно один адрес)"
"web|web.hosts|json|[tls_domain]|✘|custom:_mtdd_valid_json|до 16 DNS-имён|Публичные хосты WEB"
"web|web.base_path|string|пусто|✘|custom:_mtdd_valid_text|сегменты [A-Za-z0-9][A-Za-z0-9_-]* через /, до 128 символов|Подпуть, на котором живёт шлюз (метка v2)"
"web|web.carriers|json|[\"websocket\",\"https\"]|✘|custom:_mtdd_valid_json|websocket, https, webrtc без повторов (dev)|Носители WEB по приоритету; вместо web.carrier, вместе с ним нельзя"
"web|web.http2|bool|false|✘|bool|только с web.tls_cert_path (dev)|HTTP/2 и WebSocket поверх HTTP/2 на собственном TLS-входе"
"routing|server_hello_split|string|off|✘|enum:off,record,after_record|off, record, after_record (dev)|Один разрез внутри первой TLS-записи ответа"
"routing|hello_pace_burst|u64|0|✘|range:0:64|0..64 (dev)|Сколько ServerHello подряд получает один адрес (IPv6 по /64); 0 — темп выключен"
"routing|hello_pace_refill_ms|u64|6000|✘|range:100:600000|100..600000 (dev)|После burst — не чаще одного ServerHello на адрес за столько мс"
"routing|hello_pace_wait_max_ms|u64|10000|✘|range:0:60000|0..60000 (dev)|Очередь длиннее — соединение закрывается без ServerHello через столько мс"
"web|web.carrier|string|websocket|✘|enum:websocket,https|websocket, https, без web.carriers|Транспорт новых сессий; мост сам переходит на https, если WebSocket не открылся"
"web|web.users|json|все|✘|custom:_mtdd_valid_json|имена|Кому доступен WEB (вдобавок к личным modes пользователей; новый способ — modes)"
"web|web.decoy|string|— (обязателен)|✘|custom:_mtdd_valid_text|IP:порт|Сайт, который видят все без подлинной метки"
"web|web.token_key_path|string|web-token.key рядом с users.json|✘|custom:_mtdd_valid_text|По правилам конфигурации mtdd|Ключ подписи токенов (создаётся с правами 0600)"
"web|web.tls_cert_path|string|пусто|✘|custom:_mtdd_valid_text|задаются вместе, PEM|Свой TLS для WEB-хостов с переносом сессии в kTLS (см. ниже). Файлы перечитываются при изменении"
"web|web.tls_key_path|string|пусто|✘|custom:_mtdd_valid_text|задаются вместе, PEM|Свой TLS для WEB-хостов с переносом сессии в kTLS (см. ниже). Файлы перечитываются при изменении"
"web|web.long_poll_seconds|u64|25|✘|range:5:60|5..60|Удержание /down в транспорте https"
"web|web.reconnect_grace_seconds|u64|120|✘|range:10:3600|10..3600|Сколько живёт сессия https без запросов, а сессия WebSocket — без WebSocket, пока мост переподключается"
"web|web.batch_bytes|u64|2097152|✘|custom:_mtdd_valid_unsigned|64 КиБ..2 МиБ|Предел пакета кадров к клиенту"
"web|web.max_sessions|u64|0|✘|range:0:1000000|0..1000000|Сессий всего; 0 — без лимита"
"web|web.max_sessions_per_user|u64|0|✘|range:0:1000000|0..1000000|Сессий на пользователя (одна общая ссылка может обслуживать тысячи людей); 0 — без лимита"
"web|web.max_streams_per_session|u64|64|✘|range:1:1024|1..1024|Потоков (соединений Telegram) в сессии"
"web|web.rotate_kib_min|u64|0|✘|custom:_mtdd_valid_unsigned|0 или 64..16777216|Ротация WebSocket по объёму: мост меняет соединение после случайного объёма из диапазона (КиБ, в обе стороны); max по умолчанию равен min, 0 — выключено"
"web|web.rotate_kib_max|u64|0|✘|custom:_mtdd_valid_unsigned|0 или 64..16777216|Ротация WebSocket по объёму: мост меняет соединение после случайного объёма из диапазона (КиБ, в обе стороны); max по умолчанию равен min, 0 — выключено"
"web|web.rotate_seconds_min|u64|0|✘|range:0:86400|0..86400|Ротация WebSocket по возрасту, секунды; срабатывает то, что наступит раньше"
"web|web.rotate_seconds_max|u64|0|✘|range:0:86400|0..86400|Ротация WebSocket по возрасту, секунды; срабатывает то, что наступит раньше"
"web|web.pad_bucket_max_bytes|u64|0|✘|custom:_mtdd_valid_unsigned|0 или степень двойки 128..16384|Сообщения WebSocket короче предела дополняются до ближайшей степени двойки (в обе стороны), чтобы размеры TLS-записей не повторяли размеры сообщений Telegram; предлагается 4096"
"web|web.coalesce_ms|u64|0|✘|range:0:50|0..50|Мелкие сообщения WebSocket (меньше 16 КиБ к отправке) ждут столько миллисекунд, чтобы уйти одной записью; столько же добавляется к задержке одиночных; предлагается 5–10"
"media|shaping.media_download.user_kbps|u64|0|✔|range:0:100000000|0..100000000|Лимит на одного пользователя, кбит/с; 0 — нет"
"media|shaping.media_download.total_kbps|u64|0|✔|range:0:100000000|0..100000000|Лимит на весь сервер, кбит/с; 0 — нет"
"media|shaping.media_download.burst_kib|u64|0|✔|custom:_mtdd_valid_unsigned|0 или 16..1048576|Запас, который соединение после паузы передаёт на полной скорости, КиБ. 0 — одна секунда доли, не меньше 64 КиБ"
"media|shaping.media_download.dcs|json|[]|✔|custom:_mtdd_valid_json|−1..−5 без повторов|Какие медиа-DC затрагивает правило; пусто — все"
"media|shaping.media_upload.user_kbps|u64|0|✔|range:0:100000000|0..100000000|Лимит на одного пользователя, кбит/с; 0 — нет"
"media|shaping.media_upload.total_kbps|u64|0|✔|range:0:100000000|0..100000000|Лимит на весь сервер, кбит/с; 0 — нет"
"media|shaping.media_upload.burst_kib|u64|0|✔|custom:_mtdd_valid_unsigned|0 или 16..1048576|Запас, который соединение после паузы передаёт на полной скорости, КиБ. 0 — одна секунда доли, не меньше 64 КиБ"
"media|shaping.media_upload.dcs|json|[]|✔|custom:_mtdd_valid_json|−1..−5 без повторов|Какие медиа-DC затрагивает правило; пусто — все"
"routing|server_hello_chop_bytes|u64|0|✘|custom:_mtdd_valid_unsigned|0 или 16..1400 (dev)|Встроенная нарезка ServerHello на сегменты, байт; 0 — выключено"
"routing|server_hello_chop_limit_bytes|u64|8192|✘|range:1:65536|1..65536 (dev)|Предел нарезки ServerHello, байт"
"web|web.stall_seconds|u64|10|✘|custom:_mtdd_valid_unsigned|0 или 3..120 (dev)|Обнаружение зависшего носителя WEB, сек; 0 — выключено"
"web|web.stall_rotate_seconds_min|u64|30|✘|range:1:86400|1..86400 (dev)|Мин. интервал ротации при зависании носителя WEB, сек"
"web|web.stall_rotate_seconds_max|u64|90|✘|range:1:86400|1..86400 (dev)|Макс. интервал ротации при зависании носителя WEB, сек"
"web|web.stripes|u64|0|✘|custom:_mtdd_valid_unsigned|0 или 2..8 (dev)|Число параллельных полос WebSocket (striping); 0 — выключено"
"web|web.stripe_kib_min|u64|8|✘|range:4:4096|4..4096 (dev)|Минимальный объём полосы WEB, КиБ"
"web|web.stripe_kib_max|u64|12|✘|range:4:4096|4..4096 (dev)|Максимальный объём полосы WEB, КиБ"
"web|web.stripe_resend_ms|u64|2000|✘|range:300:30000|300..30000 (dev)|Задержка переотправки полосы WEB, мс"
"web|web.rtc_listen|json|пусто|✘|custom:_mtdd_valid_json|IPv4:порт или массив до 4 адресов (dev, MTDD_WEBRTC)|UDP-адрес WebRTC DataChannel (экспериментальный)"
"web|web.rtc_public_ip|string|пусто|✘|custom:_mtdd_valid_text|unicast IPv4 (dev, MTDD_WEBRTC)|Публичный IP для WebRTC ICE"
"web|web.rtc_delay_seconds|u64|5|✘|range:0:60|0..60 (dev)|Задержка старта WebRTC, сек"
"web|web.rtc_probe_ms|u64|3000|✘|range:500:30000|500..30000 (dev)|Таймаут пробы WebRTC, мс"
"web|web.rtc_standby_seconds|u64|30|✘|range:0:120|0..120 (dev)|Ожидание WebRTC standby, сек"
"web|web.rtc_retry_seconds|u64|300|✘|range:1:3600|1..3600 (dev)|Повторная попытка WebRTC, сек"
"web|web.rtc_return_seconds|u64|15|✘|range:1:3600|1..3600 (dev)|Возврат на WebRTC, сек"
"web|web.rtc_attempts|u64|3|✘|range:1:10|1..10 (dev)|Число попыток WebRTC"
"web|web.rtc_buffer_kib|u64|1024|✘|range:64:16384|64..16384 (dev)|Буфер WebRTC DataChannel, КиБ"
"web|web.max_rtc_associations|u64|256|✘|range:1:65536|1..65536 (dev)|Максимум WebRTC-ассоциаций на сервер"
"web|web.max_rtc_associations_per_user|u64|8|✘|range:1:65536|1..65536 (dev)|Максимум WebRTC-ассоциаций на пользователя"
"buffers|reactor_backend|string|epoll|✘|enum:epoll,io_uring,auto|epoll / io_uring / auto|Бэкенд реактора: epoll по умолчанию, io_uring (гибридный) или auto с откатом на epoll"
"buffers|worker_cpus|string|пусто|✘|custom:_mtdd_valid_worker_cpus|например 16,4-5|Явный список CPU для реакторов (требует cpu_affinity=true и workers по числу CPU)"
"buffers|accept_steering|string|hash|✘|enum:hash,cpu,numa|hash / cpu / numa|Выбор реактора для нового соединения: hash (по умолчанию), cpu (только при многоочередной NIC с разными IRQ) или numa"
"middle_proxy|me_wait_limit|u64|128|✘|range:1:1000000|1..1000000|Максимум клиентов в ожидании одного ещё не готового ME-соединения"
"middle_proxy|me_stall_reserve|bool|false|✘|bool|true / false|Разрешить попытку открыть резервный ME writer при зависании единственного"
"middle_proxy|me_media_spare|bool|false|✘|bool|true / false|Заранее открывать второй ME writer в медиа-DC при устойчивой нагрузке"
"middle_proxy|me_output_progress|bool|false|✘|bool|true / false|Дополнительное расширение медиа-очереди при записи ≥32 КиБ за 50 мс"
"suspects|hello_throttle_scan_interval_ms|u64|1000|✘|range:0:3600000|0..3600000 (мс)|Интервал полной проверки секретов для троттлированного адреса (помогает клиентам за CGNAT); 0 — никогда"
"suspects|revoked_secrets_retention_days|u64|30|✘|range:0:3650|0..3650 (дней)|Сколько дней помнить отозванные секреты (users.json.revoked), чтобы не считать их подбором; 0 — не хранить"
"suspects|ja4|bool|false|✘|bool|true / false|Таблица JA4-отпечатков ClientHello (GET /v1/ja4, mtdd_ja4_*); в mtdd 1.1.0+ выключена по умолчанию для экономии CPU"
"web|web.idle_grace_seconds|u64|0|✘|range:0:86400|0 или > reconnect_grace_seconds|Вторая фаза ожидания WEB v2: освобождает потоки и слоты, сохраняя оболочку сессии для быстрого возврата"
"web|web.queue_high_water_bytes|u64|0|✘|range:0:68719476736|0..64 ГиБ|Общий порог очередей WEB для приёма новых сессий и WebRTC; 0 — выключен"
"web|web.tls_session_tickets|bool|true|✘|bool|true / false|Билеты возобновления TLS 1.3 на собственном TLS-входе WEB"
"web|web.node_id|u64|авто|✘|range:1:65535|1..65535|Номер узла в кластере WEB за общим балансировщиком (вместе с web.token_key_path)"
)

# Порядок и подписи разделов в меню.
_MTDD_SECTIONS="connections timeouts middle_proxy buffers routing media clients suspects access web"
_mtdd_section_title() {
    case "$1" in
        connections)  echo "Подключения" ;;
        timeouts)     echo "Таймауты" ;;
        middle_proxy) echo "Middle proxy" ;;
        buffers)      echo "Буферы и потоки" ;;
        routing)      echo "Маскировка и маршруты" ;;
        media)        echo "Медиа-лимиты" ;;
        clients)      echo "Устройства и IP" ;;
        suspects)     echo "Подозрительные адреса" ;;
        web)          echo "WEB Proxy" ;;
        access)       echo "Доступ к API и метрикам" ;;
        *)            echo "$1" ;;
    esac
}

_mtdd_valid_json() {
    jq -e 'type == "array" or type == "object"' >/dev/null 2>&1 <<< "$1" || echo "Введите JSON-массив или объект"
}
_mtdd_valid_text() {
    [[ "$1" != *$'\n'* && "$1" != *$'\r'* ]] || echo "Значение должно занимать одну строку"
}
_mtdd_valid_worker_cpus() {
    [ -z "$1" ] && return 0
    [[ "$1" =~ ^[0-9]+(-[0-9]+)?(,[0-9]+(-[0-9]+)?)*$ ]] || { echo "Номера и диапазоны CPU через запятую без пробелов, например 16,4-5"; return 1; }
    python3 -I -c '
import sys
seen = set()
for tok in sys.argv[1].split(","):
    if "-" in tok:
        a, b = map(int, tok.split("-", 1))
        if a >= b or b > 4095:
            print(f"Некорректный диапазон CPU: {tok}")
            sys.exit(1)
        rng = range(a, b + 1)
    else:
        a = int(tok)
        if a > 4095:
            print(f"Некорректный номер CPU: {tok}")
            sys.exit(1)
        rng = (a,)
    for c in rng:
        if c in seen:
            print(f"Повтор CPU: {c}")
            sys.exit(1)
        seen.add(c)
' "$1"
}

_mtdd_valid_unsigned() {
    [[ "$1" =~ ^[0-9]+$ ]] || echo "Введите неотрицательное целое число"
}

_mtdd_valid_ack_timeout() {
    [[ "$1" =~ ^[0-9]+$ ]] || { echo "Должно быть целым числом"; return 1; }
    [ "$1" -eq 0 ] || { [ "$1" -ge 10 ] && [ "$1" -le 3600 ]; } || { echo "0 или 10..3600"; return 1; }
}

# Список IP/CIDR через запятую: до 64 значений, каждое проверяется как сеть.
_mtdd_valid_addrs() {
    local _v="${1// /}" _a
    [ -n "$_v" ] || { echo "Список IP или CIDR через запятую"; return 1; }
    IFS=',' read -ra _arr <<< "$_v"
    [ "${#_arr[@]}" -le 64 ] || { echo "Не больше 64 адресов"; return 1; }
    for _a in "${_arr[@]}"; do
        python3 -I -c 'import ipaddress, sys; ipaddress.ip_network(sys.argv[1], strict=False)' "$_a" 2>/dev/null \
            || { echo "Не IP и не CIDR: ${_a}"; return 1; }
    done
}

# DC через запятую: ±1…5, без 0 и повторов (203 mtdd для прямого маршрута не знает).
_mtdd_valid_dcs() {
    local _v="${1// /}" _d _seen=","
    [ -n "$_v" ] || { echo "Список DC через запятую, например 1,2,-2"; return 1; }
    IFS=',' read -ra _arr <<< "$_v"
    for _d in "${_arr[@]}"; do
        [[ "$_d" =~ ^-?[1-5]$ ]] || { echo "DC — от -5 до 5, без 0: ${_d}"; return 1; }
        [[ "$_seen" == *",${_d},"* ]] && { echo "DC повторяется: ${_d}"; return 1; }
        _seen+="${_d},"
    done
}

_mtdd_expert_find() {
    local _e _k
    for _e in "${_MTDD_CATALOG[@]}"; do
        _k="${_e#*|}"; _k="${_k%%|*}"
        [ "$_k" = "$1" ] && { echo "$_e"; return 0; }
    done
    return 1
}

# Ключ, которым в Manager распоряжается сам MTProxyL: маскировка — из
# настроек прокси, Direct для всех DC — при WARP и AWG без middle proxy.
_mtdd_expert_managed() {
    declare -F mtdd_mgr_active >/dev/null && mtdd_mgr_active || return 1
    _mtdd_mgr_is_managed_key "${1%%.*}" && return 0
    case "$1" in
        web|web.enabled|web.listen|web.trusted_proxies|web.hosts|web.base_path|web.carrier|web.carriers|web.decoy) return 0 ;;
        masking) return 0 ;;
        direct_fallback_enabled|direct_fallback_dcs)
            declare -F _mtdd_mgr_route_state >/dev/null \
                && [ "$(_mtdd_mgr_route_state | cut -d'|' -f1)" = 1 ] && return 0 ;;
    esac
    return 1
}

# Значения одним чтением: _MTDD_EV_CUR — действующий конфиг mtdd, _MTDD_EV_OVR —
# что задано вручную (Manager: tune.json; цель: ключ есть в её конфиге).
# Раньше меню звало python на каждый ключ — 27 процессов на экран.
declare -gA _MTDD_EV_CUR=() _MTDD_EV_OVR=()
_mtdd_expert_values() {
    _MTDD_EV_CUR=(); _MTDD_EV_OVR=()
    local _cfg _tune="" _k _v
    if declare -F mtdd_mgr_active >/dev/null && mtdd_mgr_active; then
        _cfg="$MTDD_MGR_CONFIG"; _tune="$MTDD_MGR_TUNE"
    else
        _cfg="${DETECTED_CONFIG_PATH:-}"
    fi
    local _jq='paths as $p | select(($p[-1] | type) == "string") | {key: ($p | join(".")), value: getpath($p)} | "\(.key)\t\(.value | if type == "string" then . else tojson end)"'
    if [ -n "$_cfg" ] && [ -r "$_cfg" ]; then
        while IFS=$'\t' read -r _k _v; do
            case "$_k" in direct_fallback_dcs|watch_ips|control_allow|metrics_allow)
                _v=$(jq -r 'if type == "array" then map(tostring) | join(",") else . end' <<< "$_v" 2>/dev/null) ;;
            esac
            [ -n "$_k" ] && _MTDD_EV_CUR[$_k]="$_v"
        done < <(jq -r "$_jq" "$_cfg" 2>/dev/null)
    fi
    if [ -n "$_tune" ]; then
        [ -r "$_tune" ] || return 0
        while IFS=$'\t' read -r _k _v; do
            case "$_k" in direct_fallback_dcs|watch_ips|control_allow|metrics_allow)
                _v=$(jq -r 'if type == "array" then map(tostring) | join(",") else . end' <<< "$_v" 2>/dev/null) ;;
            esac
            [ -n "$_k" ] && _MTDD_EV_OVR[$_k]="$_v"
        done < <(jq -r "$_jq" "$_tune" 2>/dev/null)
    else
        for _k in "${!_MTDD_EV_CUR[@]}"; do _MTDD_EV_OVR[$_k]="${_MTDD_EV_CUR[$_k]}"; done
    fi
    return 0
}

# Переносим только каталог настроек, без токенов, путей и адресов сервера.
_mtdd_install_export_args() {
    _MTDD_INSTALL_ARGS=()
    _mtdd_expert_values
    local _e _v _scope _dl_ext=false _ul_ext=false
    if [ -n "${_MTDD_EV_OVR[shaping.media_download.user_kbps]:-}" ] ||
       [ -n "${_MTDD_EV_OVR[shaping.media_download.total_kbps]:-}" ] ||
       [ -n "${_MTDD_EV_OVR[shaping.media_download.burst_kib]:-}" ] ||
       [ -n "${_MTDD_EV_OVR[shaping.media_download.dcs]:-}" ]; then
        _dl_ext=true
    fi
    if [ -n "${_MTDD_EV_OVR[shaping.media_upload.user_kbps]:-}" ] ||
       [ -n "${_MTDD_EV_OVR[shaping.media_upload.total_kbps]:-}" ] ||
       [ -n "${_MTDD_EV_OVR[shaping.media_upload.burst_kib]:-}" ] ||
       [ -n "${_MTDD_EV_OVR[shaping.media_upload.dcs]:-}" ]; then
        _ul_ext=true
    fi
    if [ "$_dl_ext" = true ]; then
        for _scope in user total; do
            _v="${_MTDD_EV_OVR[shaping.media_download.${_scope}_kbps]:-}"
            [ -n "$_v" ] || continue
            [[ "$_v" =~ ^[0-9]{1,9}$ ]] && [ "$_v" -le 100000000 ] || return 1
            _v=$(awk -v v="$_v" 'BEGIN { printf "%.3f", v / 1000 }')
            _MTDD_INSTALL_ARGS+=("--mtdd-media-${_scope}-mbps" "$_v")
        done
        _v="${_MTDD_EV_OVR[shaping.media_download.burst_kib]:-}"
        [ -n "$_v" ] && _MTDD_INSTALL_ARGS+=(--mtdd-media-burst-kib "$_v")
        _v="${_MTDD_EV_OVR[shaping.media_download.dcs]:-}"
        if [ -n "$_v" ] && [ "$_v" != "[]" ]; then
            _v=$(jq -r 'map(tostring) | join(",")' <<< "$_v" 2>/dev/null || true)
            [ -n "$_v" ] && _MTDD_INSTALL_ARGS+=(--mtdd-media-dcs "$_v")
        fi
    else
        for _scope in user total; do
            _v="${_MTDD_EV_CUR[media_${_scope}_rate_kbps]:-${_MTDD_EV_OVR[media_${_scope}_rate_kbps]:-0}}"
            [[ "$_v" =~ ^[0-9]{1,9}$ ]] && [ "$_v" -le 100000000 ] || return 1
            _v=$(awk -v v="$_v" 'BEGIN { printf "%.3f", v / 1000 }')
            _MTDD_INSTALL_ARGS+=("--mtdd-media-${_scope}-mbps" "$_v")
        done
    fi
    if [ "$_ul_ext" = true ]; then
        for _scope in user total; do
            _v="${_MTDD_EV_OVR[shaping.media_upload.${_scope}_kbps]:-}"
            [ -n "$_v" ] || continue
            [[ "$_v" =~ ^[0-9]{1,9}$ ]] && [ "$_v" -le 100000000 ] || return 1
            _v=$(awk -v v="$_v" 'BEGIN { printf "%.3f", v / 1000 }')
            _MTDD_INSTALL_ARGS+=("--mtdd-media-upload-${_scope}-mbps" "$_v")
        done
        _v="${_MTDD_EV_OVR[shaping.media_upload.burst_kib]:-}"
        [ -n "$_v" ] && _MTDD_INSTALL_ARGS+=(--mtdd-media-upload-burst-kib "$_v")
        _v="${_MTDD_EV_OVR[shaping.media_upload.dcs]:-}"
        if [ -n "$_v" ] && [ "$_v" != "[]" ]; then
            _v=$(jq -r 'map(tostring) | join(",")' <<< "$_v" 2>/dev/null || true)
            [ -n "$_v" ] && _MTDD_INSTALL_ARGS+=(--mtdd-media-upload-dcs "$_v")
        fi
    fi
    for _e in "${_MTDD_CATALOG[@]}"; do
        _expert_parse "$_e"
        case "$EXPERT_P_KEY" in
            masking|media_user_rate_kbps|media_total_rate_kbps|shaping.media_download.*|shaping.media_upload.*) continue ;;
        esac
        _mtdd_expert_managed "$EXPERT_P_KEY" && continue
        [ "${_MTDD_EV_OVR[$EXPERT_P_KEY]+set}" = set ] || continue
        _v="${_MTDD_EV_OVR[$EXPERT_P_KEY]}"
        _MTDD_INSTALL_ARGS+=(--mtdd-tune "${EXPERT_P_KEY}=${_v}")
    done
    return 0
}

# Каталог для панели — та же форма, что expert_catalog_json у telemt.
mtdd_expert_catalog_json() {
    local _rtc=false
    declare -F mtdd_supports >/dev/null && mtdd_supports webrtc && _rtc=true
    _mtdd_expert_values
    local _e _first=1 _ovr _hot
    printf '['
    for _e in "${_MTDD_CATALOG[@]}"; do
        if [[ "$_e" == web\|web.rtc_* || "$_e" == web\|web.max_rtc_* ]] && [ "$_rtc" = false ]; then continue; fi
        _expert_parse "$_e"
        _ovr="${_MTDD_EV_OVR[$EXPERT_P_KEY]:-}"
        _hot=false; [ "$EXPERT_P_HOT" = "✔" ] && _hot=true
        [ $_first -eq 1 ] || printf ','
        _first=0
        printf '{"section":"%s","key":"%s","type":"%s","default":"%s","hot_reload":%s,"validator":"%s","hint":"%s","description":"%s","override":"%s","has_override":%s,"managed":%s,"current":"%s"}' \
            "$(json_escape "$EXPERT_P_SECTION")" "$(json_escape "$EXPERT_P_KEY")" "$(json_escape "$EXPERT_P_TYPE")" \
            "$(json_escape "$EXPERT_P_DEFAULT")" "$_hot" "$(json_escape "$EXPERT_P_VALIDATOR")" \
            "$(json_escape "$EXPERT_P_HINT")" "$(json_escape "$EXPERT_P_DESC")" "$(json_escape "$_ovr")" \
            "$([ -n "$_ovr" ] && echo true || echo false)" \
            "$(_mtdd_expert_managed "$EXPERT_P_KEY" && echo true || echo false)" \
            "$(json_escape "${_MTDD_EV_CUR[$EXPERT_P_KEY]:-}")"
    done
    printf ']\n'
}

mtdd_expert_overrides_json() {
    _mtdd_expert_values
    local _e _first=1 _ovr
    printf '['
    for _e in "${_MTDD_CATALOG[@]}"; do
        _expert_parse "$_e"
        _ovr="${_MTDD_EV_OVR[$EXPERT_P_KEY]:-}"
        [ -n "$_ovr" ] || continue
        _mtdd_expert_managed "$EXPERT_P_KEY" && continue
        [ $_first -eq 1 ] || printf ','
        _first=0
        printf '{"section":"%s","key":"%s","value":"%s"}' \
            "$(json_escape "$EXPERT_P_SECTION")" "$(json_escape "$EXPERT_P_KEY")" "$(json_escape "$_ovr")"
    done
    printf ']\n'
}

# Текстовый список: раздел, ключ, значение (или умолчание), диапазон.
mtdd_expert_show() {
    local _rtc=false
    declare -F mtdd_supports >/dev/null && mtdd_supports webrtc && _rtc=true
    _mtdd_expert_values
    echo ""; draw_header "ЭКСПЕРТНЫЕ ПАРАМЕТРЫ MTDD"; echo ""
    local _sec _e _v _mark _n=0
    for _sec in $_MTDD_SECTIONS; do
        echo -e "  ${BOLD}$(_mtdd_section_title "$_sec")${NC}"
        for _e in "${_MTDD_CATALOG[@]}"; do
            [ "${_e%%|*}" = "$_sec" ] || continue
            if [[ "$_e" == web\|web.rtc_* || "$_e" == web\|web.max_rtc_* ]] && [ "$_rtc" = false ]; then continue; fi
            _expert_parse "$_e"; _n=$((_n + 1))
            _v="${_MTDD_EV_OVR[$EXPERT_P_KEY]:-}"
            _mark=""; [ "$EXPERT_P_HOT" = "✔" ] && _mark=" ${DIM}⚡${NC}"
            if _mtdd_expert_managed "$EXPERT_P_KEY"; then
                printf "  %3s  %-28s %s %b\n" "$_n" "$EXPERT_P_KEY" "${_MTDD_EV_CUR[$EXPERT_P_KEY]:-—}" "${DIM}(задаёт MTProxyL)${NC}"
            elif [ -n "$_v" ]; then
                printf "  %3s  %-28s %b %b%b\n" "$_n" "$EXPERT_P_KEY" "${GREEN}${_v}${NC}" "${DIM}(умолч. ${EXPERT_P_DEFAULT:-нет}; ${EXPERT_P_HINT})${NC}" "$_mark"
            else
                printf "  %3s  %-28s %b%b\n" "$_n" "$EXPERT_P_KEY" "${DIM}${EXPERT_P_DEFAULT:-нет} · ${EXPERT_P_HINT}${NC}" "$_mark"
            fi
        done
    done
    echo ""
    if declare -F mtdd_mgr_active >/dev/null && mtdd_mgr_active; then
        echo -e "  ${DIM}Зелёным — задано вами, серым — умолчание mtdd и допустимые значения.${NC}"
    else
        echo -e "  ${DIM}Зелёным — ключ есть в конфиге цели (его мог записать и её установщик), серым — умолчание mtdd.${NC}"
    fi
    echo -e "  ${DIM}⚡ — применяется без обрыва клиентов, остальное — перезапуском mtdd.${NC}"
    echo ""
}

# Значение из ввода → JSON для конфига mtdd.
_mtdd_expert_json() {
    local _type="$1" _v="$2"
    case "$_type" in
        list)
            # DC — числа без кавычек, адреса и CIDR — строки.
            local _arr _item _res=""
            IFS=',' read -ra _arr <<< "${_v// /}"
            for _item in "${_arr[@]}"; do
                if [[ "$_item" =~ ^-?[0-9]+$ ]]; then _res+="${_res:+,}${_item}"
                else _res+="${_res:+,}\"${_item}\""; fi
            done
            echo "[${_res}]" ;;
        json) printf '%s\n' "$_v" ;;
        bool) echo "$_v" ;;
        u32|u64) echo "$((10#$_v))" ;;
        *) python3 -I -c 'import json,sys; print(json.dumps(sys.argv[1]))' "$_v" ;;
    esac
}

_MTDD_EXPERT_PENDING() { echo "${INSTALL_DIR}/cache/mtdd-expert-pending"; }

# Отложенное применение (--no-apply, как у панели): что-то «холодное» —
# перезапуск, только «горячие» — reload без обрыва.
_mtdd_expert_mark_pending() {
    local _f; _f=$(_MTDD_EXPERT_PENDING)
    mkdir -p "${_f%/*}" 2>/dev/null
    echo "$1" >> "$_f"
}

mtdd_expert_apply() {
    local _f; _f=$(_MTDD_EXPERT_PENDING)
    if [ ! -s "$_f" ]; then log_info "Применять нечего — изменения уже действуют"; return 0; fi
    local _restart=false
    grep -qx restart "$_f" && _restart=true
    if [ "$_restart" = true ]; then
        _mtdd_mgr_stopped 2>/dev/null || mtdd_restart || return 1
        log_success "mtdd перезапущен с новыми параметрами"
    else
        mtdd_reload || return 1
        log_success "Применено без обрыва клиентов (reload)"
    fi
    rm -f "$_f"
}

_mtdd_expert_apply_one() {
    local _hot="$1" _apply="$2"
    if [ "$_apply" != true ]; then
        _mtdd_expert_mark_pending "$([ "$_hot" = "✔" ] && echo hot || echo restart)"
        return 0
    fi
    if [ "$_hot" = "✔" ]; then
        mtdd_reload || return 1
        # Сборка без SIGHUP или остановленная служба — reload ушёл в перезапуск
        # или ждёт запуска: это не ошибка.
        [ "${MTDD_RELOAD_HOT:-false}" = true ] && log_info "Применено без обрыва клиентов (reload)"
        return 0
    fi
    _mtdd_mgr_stopped 2>/dev/null || mtdd_restart
}

# expert set <раздел> <ключ> <значение> [--no-apply]; раздел можно опустить.
mtdd_expert_set() {
    local _apply=true _a; local -a _pos=()
    for _a in "$@"; do
        case "$_a" in --no-apply) _apply=false ;; --raw) ;; *) _pos+=("$_a") ;; esac
    done
    local _key _val
    if [ "${#_pos[@]}" -ge 3 ]; then _key="${_pos[1]}"; _val="${_pos[2]}"
    else _key="${_pos[0]:-}"; _val="${_pos[1]:-}"; fi
    [ -n "$_key" ] && [ -n "$_val" ] || { log_error "Использование: mtproxyl expert set [раздел] <ключ> <значение>"; return 1; }
    local _e; _e=$(_mtdd_expert_find "$_key") || {
        log_error "Параметра ${_key} нет в каталоге mtdd"
        log_info "Список: mtproxyl expert list"; return 1; }
    _expert_parse "$_e"
    if _mtdd_expert_managed "$_key"; then
        case "$_key" in
            masking) log_error "Маскировку задаёт MTProxyL: mtproxyl settings set MASKING_ENABLED true|false" ;;
            web*) log_error "${_key} задаётся в разделе WEB: mtproxyl web" ;;
            *) log_error "${_key} задаётся настройками MTProxyL или маршрута" ;;
        esac
        return 1
    fi
    local _verr; _verr=$(_expert_validate "$EXPERT_P_VALIDATOR" "$_val" 2>&1)
    [ -z "$_verr" ] || { log_error "${_key}: ${_verr}"; return 1; }
    local _hot="$EXPERT_P_HOT" _json
    _json=$(_mtdd_expert_json "$EXPERT_P_TYPE" "$_val") || return 1
    local -a _clear=()
    case "$_key" in
        web.carriers) _clear+=(web.carrier=@unset) ;;
        web.carrier) _clear+=(web.carriers=@unset) ;;
    esac
    mtdd_config_set "${_clear[@]}" "${_key}=${_json}" || return 1
    log_success "${_key} = ${_val}"
    _mtdd_expert_apply_one "$_hot" "$_apply"
}

mtdd_expert_clear() {
    local _apply=true _a; local -a _pos=()
    for _a in "$@"; do
        case "$_a" in --no-apply) _apply=false ;; *) _pos+=("$_a") ;; esac
    done
    local _key=""
    [ "${#_pos[@]}" -gt 0 ] && _key="${_pos[$(( ${#_pos[@]} - 1 ))]}"
    [ -n "$_key" ] || { log_error "Использование: mtproxyl expert clear [раздел] <ключ> | all"; return 1; }
    if [ "$_key" = all ]; then
        _mtdd_expert_values
        local _e _pairs=() _hotall=✔
        for _e in "${_MTDD_CATALOG[@]}"; do
            _expert_parse "$_e"
            _mtdd_expert_managed "$EXPERT_P_KEY" && continue
            [ -n "${_MTDD_EV_OVR[$EXPERT_P_KEY]:-}" ] || continue
            _pairs+=("${EXPERT_P_KEY}=@unset")
            [ "$EXPERT_P_HOT" = "✔" ] || _hotall=✘
        done
        [ "${#_pairs[@]}" -gt 0 ] || { log_info "Своих значений нет"; return 0; }
        mtdd_config_set "${_pairs[@]}" || return 1
        log_success "Сброшено к умолчаниям mtdd: ${#_pairs[@]}"
        _mtdd_expert_apply_one "$_hotall" "$_apply"
        return
    fi
    local _e; _e=$(_mtdd_expert_find "$_key") || { log_error "Параметра ${_key} нет в каталоге mtdd"; return 1; }
    _expert_parse "$_e"
    _expert_parse "$_e"
    _mtdd_expert_managed "$_key" && { log_error "${_key} задаёт MTProxyL"; return 1; }
    mtdd_config_set "${_key}=@unset" || return 1
    log_success "${_key} снят (умолчание mtdd: ${EXPERT_P_DEFAULT:-нет})"
    _mtdd_expert_apply_one "$EXPERT_P_HOT" "$_apply"
}

handle_mtdd_expert_command() {
    local _sub="${1:-list}"; shift 2>/dev/null || true
    case "$_sub" in
        list|status)
            case "${1:-}" in
                --json)    mtdd_expert_overrides_json ;;
                --catalog) mtdd_expert_catalog_json ;;
                *)         mtdd_expert_show ;;
            esac ;;
        set)   check_root; mtdd_expert_set "$@" ;;
        clear) check_root; mtdd_expert_clear "$@" ;;
        apply) check_root; mtdd_expert_apply ;;
        *)
            echo -e "  ${BOLD}Экспертные параметры mtdd:${NC}"
            echo -e "    ${GREEN}expert list${NC}                          Параметры, умолчания и диапазоны"
            echo -e "    ${GREEN}expert list --catalog${NC}                Каталог (JSON)"
            echo -e "    ${GREEN}expert set${NC} [раздел] <ключ> <значение>  Задать"
            echo -e "    ${GREEN}expert clear${NC} [раздел] <ключ> | all     Вернуть умолчание mtdd"
            echo -e "    ${GREEN}expert apply${NC}                         Применить отложенное (--no-apply)"
            echo -e "    ${DIM}mtproxyl tune … — то же самое, старое имя${NC}" ;;
    esac
}

# Меню: список с номерами, выбор — карточка параметра и ввод.
tui_mtdd_expert_menu() {
    local _rtc=false
    declare -F mtdd_supports >/dev/null && mtdd_supports webrtc && _rtc=true
    local _MTDD_SECTIONS="${1:-$_MTDD_SECTIONS}"
    while true; do
        clear_screen
        mtdd_expert_show
        local -a _keys=()
        local _e _sec
        for _sec in $_MTDD_SECTIONS; do
            for _e in "${_MTDD_CATALOG[@]}"; do
                [ "${_e%%|*}" = "$_sec" ] || continue
                if [[ "$_e" == web\|web.rtc_* || "$_e" == web\|web.max_rtc_* ]] && [ "$_rtc" = false ]; then continue; fi
                _expert_parse "$_e"; _keys+=("$EXPERT_P_KEY")
            done
        done
        echo -e "  ${DIM}[номер] — изменить · [r номер] — вернуть умолчание · [0] — назад${NC}"
        local _sel; read_line _sel "  Выбор: "
        case "$_sel" in
            0|"") return ;;
            r\ *|R\ *)
                local _n="${_sel#* }"
                [[ "$_n" =~ ^[0-9]+$ ]] && [ "$_n" -ge 1 ] && [ "$_n" -le "${#_keys[@]}" ] \
                    && { mtdd_expert_clear "${_keys[$((_n - 1))]}" || true; press_any_key; } ;;
            *)
                [[ "$_sel" =~ ^[0-9]+$ ]] && [ "$_sel" -ge 1 ] && [ "$_sel" -le "${#_keys[@]}" ] || continue
                local _k="${_keys[$((_sel - 1))]}"
                _e=$(_mtdd_expert_find "$_k"); _expert_parse "$_e"
                echo ""
                echo -e "  ${BOLD}${_k}${NC} — ${EXPERT_P_DESC}"
                echo -e "  ${DIM}Умолчание: ${EXPERT_P_DEFAULT:-нет} · допустимо: ${EXPERT_P_HINT} · $([ "$EXPERT_P_HOT" = "✔" ] && echo "без обрыва клиентов" || echo "перезапуск mtdd")${NC}"
                echo -e "  ${DIM}Сейчас: ${_MTDD_EV_OVR[$_k]:-умолчание}${NC}"
                local _v; read_line _v "  ${BOLD}Новое значение (Enter — отмена):${NC} "
                [ -n "$_v" ] && { mtdd_expert_set "$_k" "$_v" || true; press_any_key; } ;;
        esac
    done
}
