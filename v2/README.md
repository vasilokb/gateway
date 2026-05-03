# Версия 2: Ingress + API Gateway

> Реальная банковская архитектура: Ingress (труба) → API Gateway (мозг) → Pods

## Суть

V2 добавляет слой API Gateway между Ingress и бэкендами. Ingress становится пассивной трубой — только TLS termination и маршрутизация по Host. Вся бизнес-логика (аутентификация, канарейка, rate limiting) переходит в API Gateway на OpenResty.

Это паттерн, который используется в реальных банковских системах: платформенная команда владеет Ingress, команда безопасности владеет API Gateway, команды разработки владеют своими бэкендами. Каждый слой — отдельный Deployment с отдельным жизненным циклом.

## Архитектура

```
Клиент ──HTTPS + JWT──► Ingress Controller (NGINX)
                           │  TLS termination (пассивная труба)
                           │  Host: hello.local → api-gateway:80
                           ▼
                    API Gateway (OpenResty, 2 replicas)
                      ┌────┼────┐
                      │    │    │
                      │    │    ├─ Rate Limiting (100 r/s, burst 50)
                      │    │    ├─ JWT Auth (access_by_lua)
                      │    │    └─ Canary (Lua random 90/10)
                      │    │
              ┌───────┘    └────────┐
              ▼                     ▼
     Service hello-service-v1   Service hello-service-v2-beta
     (Stable, 3 replicas)       (Canary, 1 replica)
              │                     │
              ▼                     ▼
          Pod v1 × 3            Pod v2-beta × 1
```

## Ключевой паттерн: Ingress = труба, API Gateway = мозг

В V1 Ingress Controller был единственной точкой интеллекта. В V2 Ingress лишён всех аннотаций бизнес-логики — он только терминирует TLS и передаёт трафик дальше. Вся логика живёт в API Gateway:

| Ответственность | V1 (где?) | V2 (где?) |
|---|---|---|
| TLS termination | Ingress | Ingress |
| Аутентификация | — | API Gateway (Lua) |
| Rate limiting | — | API Gateway (nginx) |
| Canary deployment | — | API Gateway (Lua) |
| Маршрутизация | Ingress | API Gateway (upstream) |

## Структура файлов

| Файл | Kind | Назначение |
|---|---|---|
| `Dockerfile` | — | Образ `nginx:alpine` для Stable-бэкенда (v1) |
| `Dockerfile.v2-beta` | — | Образ `nginx:alpine` для Canary-бэкенда (v2-beta) |
| `Dockerfile.api-gateway` | — | Образ `openresty/openresty:alpine` — NGINX + LuaJIT |
| `nginx.conf` | — | Конфигурация OpenResty: upstream, rate limit, JWT, canary |
| `jwt-validator.lua` | — | Lua-модуль проверки JWT (Auth Offloading) |
| `app-v1.yaml` | Deployment + Service | Stable-бэкенд: 3 реплики, селектор `app=hello, version=v1` |
| `app-v2-beta.yaml` | Deployment + Service | Canary-бэкенд: 1 реплика, селектор `app=hello, version=v2-beta` |
| `api-gateway.yaml` | Deployment + Service | API Gateway: 2 реплики, readiness probe `/health` |
| `ingress.yaml` | Ingress | Пассивный Ingress: `hello.local/` → `api-gateway:80`, TLS |
| `tls-secret.yaml` | Secret | Самоподписанный сертификат для `hello.local` |
| `deploy.ps1` | — | Автоматический деплой |
| `test.ps1` | — | Автоматическое тестирование |
| `deployment.puml` | — | PlantUML-диаграмма архитектуры |

## Компоненты

### Ingress (пассивный)

В отличие от V1, Ingress в V2 не содержит никакой бизнес-логики:

```yaml
annotations:
  nginx.ingress.kubernetes.io/ssl-redirect: "true"
  nginx.ingress.kubernetes.io/backend-protocol: "HTTP"
```

Единственная задача — терминировать TLS и передать трафик на `api-gateway:80`. Никаких `rewrite-target`, `canary`, `auth-url` или других аннотаций. Ingress — это труба.

### API Gateway (OpenResty)

API Gateway — это отдельный Deployment из 2 реплик на базе OpenResty (NGINX + LuaJIT). OpenResty позволяет писать логику на Lua внутри request processing pipeline NGINX, используя директивы `access_by_lua_block` и `content_by_lua_block`.

#### nginx.conf

Конфигурация реализует три механизма защиты:

**1. Rate Limiting** — защита от DDoS на уровне nginx:

```nginx
limit_req_zone $binary_remote_addr zone=api_limit:10m rate=100r/s;

location / {
    limit_req zone=api_limit burst=50 nodelay;
    ...
}
```

- Лимит: 100 запросов/сек на IP
- Burst: 50 дополнительных запросов обрабатываются мгновенно (nodelay)
- Зона: 10 MB памяти (~160 000 IP-адресов)

**2. JWT Authentication** — Auth Offloading через Lua:

```nginx
location / {
    access_by_lua_block {
        local jwt = require "jwt-validator"
        jwt.validate_jwt()
    }
    ...
}
```

Проверка выполняется **до** того, как запрос достигнет бэкенда. Это и есть Auth Offloading — бэкенды не знают о JWT, они получают уже аутентифицированные запросы с заголовками `X-User-ID`, `X-User-Role`, `X-Auth-Status`.

**3. Canary Deployment** — 90/10 через Lua random:

```nginx
content_by_lua_block {
    math.randomseed(ngx.now() * 1000)
    local roll = math.random(1, 100)
    if roll <= 10 then
        ngx.var.canary = "v2-beta"
        ngx.exec("@v2_beta")
    else
        ngx.var.canary = "v1"
        ngx.exec("@v1")
    end
}
```

Canary реализован на Lua внутри API Gateway, а не через Ingress-аннотации. Это даёт полный контроль над логикой распределения трафика без vendor lock-in.

#### jwt-validator.lua

Lua-модуль реализует паттерн Auth Offloading:

1. Проверяет наличие заголовка `Authorization` → 401 если нет
2. Извлекает Bearer token → 401 если формат неверный
3. Валидирует token (демо: принимает `demo-*`, `valid-*`, `test-token`) → 403 если невалидный
4. Устанавливает заголовки `X-User-ID`, `X-User-Role`, `X-Auth-Status` для бэкенда

В продакшене вместо демо-проверки будет верификация JWT-подписи (HMAC/RSA), проверка expiry, audience, issuer.

#### Health endpoint

```nginx
location /health {
    access_log off;
    return 200 '{"status":"ok","gateway":"openresty-api-gateway"}';
}
```

Публичный endpoint без JWT — используется Kubernetes readiness probe. Если API Gateway не healthy, Service перестаёт направлять на него трафик.

### Бэкенды

Два отдельных Deployment с отдельными Service:

- **hello-v1** (Stable): 3 реплики, селектор `app=hello, version=v1`, образ `my-hello-app:v1`
- **hello-v2-beta** (Canary): 1 реплика, селектор `app=hello, version=v2-beta`, образ `my-hello-app:v2-beta`

Разделение через label `version` позволяет Service маршрутизировать трафик на нужную версию. API Gateway явно выбирает upstream: `hello_v1` или `hello_v2_beta`.

## Предпосылки

Те же, что и для V1, плюс:

- Docker Desktop с запущенным демоном
- minikube с драйвером Docker
- kubectl
- curl

## Запуск

### Деплой

```powershell
.\deploy.ps1
```

Скрипт выполняет:

1. Проверяет запущен ли minikube
2. Включает Ingress-аддон
3. Собирает 3 Docker-образа: `my-hello-app:v1`, `my-hello-app:v2-beta`, `my-api-gateway:v2fix`
4. Загружает образы в minikube
5. Удаляет предыдущие ресурсы, применяет все манифесты
6. Ждёт готовности Deployment `hello-v1` и `api-gateway`

### Тестирование

```powershell
.\test.ps1
```

Скрипт выполняет 3 теста через `kubectl port-forward` на порт 8443 (HTTPS):

### Test 1: TLS Termination

```powershell
curl.exe -sk https://127.0.0.1:8443/ -H "Host: hello.local" -H "Authorization: Bearer demo-token"
```

Проверяет полную цепочку: HTTPS → Ingress (TLS terminate) → API Gateway (JWT check) → Backend. Ожидаемый результат — HTML с `HELLO ASTON V1` или `HELLO ASTON V2-BETA`.

### Test 2: JWT Authentication

**Без токена (ожидаем 401):**

```powershell
curl.exe -sk https://127.0.0.1:8443/ -H "Host: hello.local"
# → {"error": "Missing Authorization header"}
```

**С валидным токеном (ожидаем 200):**

```powershell
curl.exe -sk https://127.0.0.1:8443/ -H "Host: hello.local" -H "Authorization: Bearer demo-token"
# → <html><body><h1>HELLO ASTON V1</h1>...
```

**С невалидным токеном (ожидаем 403):**

```powershell
curl.exe -sk https://127.0.0.1:8443/ -H "Host: hello.local" -H "Authorization: Bearer wrong-token"
# → {"error": "Invalid or expired token"}
```

Допустимые токены для демо: `demo-*`, `valid-*`, `test-token`.

### Test 3: Canary (10% → v2-beta)

```powershell
for ($i = 1; $i -le 20; $i++) {
    curl.exe -sk https://127.0.0.1:8443/ -H "Host: hello.local" -H "Authorization: Bearer demo-token"
}
```

20 запросов распределяются между Stable и Canary. Ожидаемое соотношение ~18:2 (90/10). Пример вывода:

```
[1] STABLE  (v1)
[2] STABLE  (v1)
[3] CANARY  (v2-beta)
...
[9] CANARY  (v2-beta)
[10] STABLE  (v1)
```

## Ручное тестирование

```powershell
# Port-forward к Ingress Controller
kubectl port-forward -n ingress-nginx svc/ingress-nginx-controller 8443:443

# В другом терминале

# HTTPS с JWT
curl.exe -sk https://127.0.0.1:8443/ -H "Host: hello.local" -H "Authorization: Bearer demo-token"

# Без JWT (401)
curl.exe -sk https://127.0.0.1:8443/ -H "Host: hello.local"

# Health check API Gateway напрямую
kubectl port-forward svc/api-gateway 8888:80
curl.exe -s http://127.0.0.1:8888/health
# → {"status":"ok","gateway":"openresty-api-gateway"}

# Проверка подов
kubectl get pods
```

## Проблемы V2 (почему нужен переход к V3)

| Проблема | Следствие |
|---|---|
| Ingress — vendor-specific API | Аннотации `nginx.ingress.kubernetes.io/*` привязаны к NGINX Ingress Controller |
| Нет стандарта для API Gateway | Каждый шлюз — кастомная конфигурация, нет переносимости |
| Ingress не выражает роли | Невозможно декларативно описать, кто владеет маршрутом |
| Нет поддержки нескольких команд | Один Ingress — один набор правил, нет разделения по владельцам |
| Кросс-неймспейс маршрутизация | Ingress не может направлять трафик в другой namespace без костылей |

V3 решает эти проблемы переходом на Gateway API — стандартный Kubernetes API, который заменяет Ingress и даёт рольовую модель (GatewayClass → Gateway → HTTPRoute).
