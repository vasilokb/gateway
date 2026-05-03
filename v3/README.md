# Версия 3: Gateway API + API Gateway

> Эволюция стандарта — без Vendor Lock-in: Gateway API → API Gateway → Pods

## Суть

V3 заменяет Ingress на Gateway API — стандартный Kubernetes API для маршрутизации входного трафика. API Gateway на OpenResty остаётся **идентичным** V2 — меняется только точка входа: Ingress (vendor-specific) → Gateway API (Kubernetes standard).

Это ключевая эволюция: Ingress — это API первого поколения с аннотациями, привязанными к конкретному контроллеру. Gateway API — это стандарт второго поколения с нативными полями, рольовой моделью и расширяемостью. Под капотом тот же NGINX, но интерфейс стандартный.

## Архитектура

```
Клиент ──HTTPS + JWT──► NGINX Gateway Fabric
                           │  Gateway API (стандарт Kubernetes)
                           │  kind: Gateway → TLS termination
                           │  kind: HTTPRoute → hello.local/ → api-gateway:80
                           │  + header X-Gateway-Type: gateway-api-v3
                           ▼
                    API Gateway (OpenResty, 2 replicas)
                      ┌────┼────┐
                      │    │    ├─ Rate Limiting (100 r/s, burst 50)
                      │    │    ├─ JWT Auth (access_by_lua)
                      │    │    └─ Canary (Lua random 90/10)
              ┌───────┘    └────────┐
              ▼                     ▼
     Service hello-service-v1   Service hello-service-v2-beta
     (Stable, 3 replicas)       (Canary, 1 replica)
              │                     │
              ▼                     ▼
          Pod v1 × 3            Pod v2-beta × 1
```

## Ключевая разница V2 → V3

Только один слой изменился — точка входа. Всё остальное идентично:

| Слой | V2 (Ingress) | V3 (Gateway API) | Изменился? |
|---|---|---|---|
| Точка входа | `kind: Ingress` | `kind: Gateway` + `kind: HTTPRoute` | **ДА** |
| Реализация | NGINX Ingress Controller | NGINX Gateway Fabric | **ДА** |
| API Gateway | OpenResty | OpenResty (тот же) | Нет |
| JWT / Canary / Rate | `nginx.conf` + Lua | `nginx.conf` + Lua (те же) | Нет |
| Backend pods | hello-v1 + v2-beta | hello-v1 + v2-beta (те же) | Нет |

## Почему Gateway API лучше Ingress

### Ingress (V2) — vendor-specific

```yaml
apiVersion: networking.k8s.io/v1
kind: Ingress
metadata:
  name: hello-ingress
  annotations:
    nginx.ingress.kubernetes.io/ssl-redirect: "true"        # ← привязка к NGINX
    nginx.ingress.kubernetes.io/backend-protocol: "HTTP"     # ← привязка к NGINX
    nginx.ingress.kubernetes.io/canary: "true"               # ← привязка к NGINX
    nginx.ingress.kubernetes.io/auth-url: "http://..."       # ← привязка к NGINX
spec:
  ingressClassName: nginx                                     # ← привязка к NGINX
```

Все аннотации `nginx.ingress.kubernetes.io/*` — это vendor-specific расширения. Переход на другой Ingress Controller (Envoy, Traefik, HAProxy) означает переписывание всех аннотаций.

### Gateway API (V3) — стандарт Kubernetes

```yaml
apiVersion: gateway.networking.k8s.io/v1
kind: Gateway
spec:
  gatewayClassName: nginx          # ← реализация, можно поменять
  listeners:
  - protocol: HTTPS                # ← нативное поле, не аннотация
    tls:
      mode: Terminate              # ← нативное поле
      certificateRefs: [...]

---
apiVersion: gateway.networking.k8s.io/v1
kind: HTTPRoute
spec:
  parentRefs:
  - name: hello-gateway            # ← привязка к Gateway
    sectionName: https             # ← выбор listener'а
  hostnames: ["hello.local"]
  rules:
  - matches:
    - path:
        type: PathPrefix           # ← нативное поле
        value: /
    backendRefs:
    - name: api-gateway
      port: 80
    filters:                       # ← нативная функциональность
    - type: RequestHeaderModifier
      requestHeaderModifier:
        add:
        - name: X-Gateway-Type
          value: "gateway-api-v3"
```

Все поля — нативная часть стандарта `gateway.networking.k8s.io/v1`. Нет аннотаций, нет vendor lock-in.

### Рольовая модель Gateway API

Gateway API вводит три роли с чётким разделением ответственности:

| Роль | Ресурс | Кто владеет | Что делает |
|---|---|---|---|
| Infrastructure Provider | `GatewayClass` | Платформенная команда | Определяет реализацию (NGINX, Envoy, Traefik) |
| Cluster Operator | `Gateway` | Платформенная команда | Определяет точку входа, listeners, TLS |
| Application Developer | `HTTPRoute` | Команда разработки | Определяет маршруты к своим сервисам |

В V2 вся конфигурация была в одном Ingress-объекте. В V3 — три отдельных ресурса с разными владельцами.

## Структура файлов

| Файл | Kind | Назначение |
|---|---|---|
| `gateway.yaml` | Gateway | Точка входа: listeners HTTP:80 и HTTPS:443, TLS termination |
| `httproute.yaml` | HTTPRoute | Маршрут: `hello.local/` → `api-gateway:80`, header `X-Gateway-Type` |
| `Dockerfile.api-gateway` | — | Образ OpenResty (идентичен V2) |
| `nginx.conf` | — | Конфигурация OpenResty: JWT, Canary, Rate Limit (идентична V2) |
| `jwt-validator.lua` | — | Lua-модуль JWT (идентичен V2) |
| `api-gateway.yaml` | Deployment + Service | API Gateway: 2 реплики, readiness probe `/health` (идентичен V2) |
| `app-v1.yaml` | Deployment + Service | Stable-бэкенд: 3 реплики (идентичен V2) |
| `app-v2-beta.yaml` | Deployment + Service | Canary-бэкенд: 1 реплика (идентичен V2) |
| `Dockerfile` | — | Образ `nginx:alpine` для Stable (идентичен V2) |
| `Dockerfile.v2-beta` | — | Образ `nginx:alpine` для Canary (идентичен V2) |
| `tls-secret.yaml` | Secret | Самоподписанный сертификат для `hello.local` |
| `deploy.ps1` | — | Автоматический деплой (включая установку Gateway API CRDs и NGINX Gateway Fabric) |
| `test.ps1` | — | Автоматическое тестирование |
| `deployment.puml` | — | PlantUML-диаграмма архитектуры |

## Компоненты

### Gateway API Layer (новый слой)

#### GatewayClass

Ресурс `GatewayClass` определяет реализацию Gateway API. В данном случае — NGINX Gateway Fabric:

```yaml
apiVersion: gateway.networking.k8s.io/v1
kind: GatewayClass
metadata:
  name: nginx
spec:
  controllerName: gateway.nginx.org/nginx-gateway-controller
```

GatewayClass создаётся при установке NGINX Gateway Fabric. Если нужно сменить реализацию — достаточно создать другой GatewayClass (Envoy Gateway, Traefik, Istio) и указать его в Gateway.

#### Gateway

Ресурс `Gateway` — это инфраструктурная точка входа. Владелец — платформенная команда.

```yaml
apiVersion: gateway.networking.k8s.io/v1
kind: Gateway
metadata:
  name: hello-gateway
spec:
  gatewayClassName: nginx
  listeners:
  - name: http
    protocol: HTTP
    port: 80
    allowedRoutes:
      namespaces:
        from: Same
  - name: https
    protocol: HTTPS
    port: 443
    tls:
      mode: Terminate
      certificateRefs:
      - name: hello-tls-secret
    allowedRoutes:
      namespaces:
        from: Same
```

Ключевые отличия от Ingress:

- **Listeners вместо rules** — каждый listener описывает точку входа (протокол, порт, TLS)
- **allowedRoutes** — ограничение, какие HTTPRoute могут привязаться к listener
- **namespaces.from: Same** — только HTTPRoute из того же namespace
- **tls.mode: Terminate** — нативное поле вместо аннотации `ssl-redirect`

NGINX Gateway Fabric автоматически создаёт Service и Deployment для проксирования трафика. Имя Service: `hello-gateway-nginx` (паттерн `{gateway-name}-nginx`).

#### HTTPRoute

Ресурс `HTTPRoute` — это декларативный маршрут. Владелец — команда разработки.

```yaml
apiVersion: gateway.networking.k8s.io/v1
kind: HTTPRoute
metadata:
  name: hello-route
spec:
  parentRefs:
  - name: hello-gateway
    sectionName: https             # привязка к конкретному listener
  hostnames: ["hello.local"]
  rules:
  - matches:
    - path:
        type: PathPrefix
        value: /
    backendRefs:
    - name: api-gateway
      port: 80
    filters:
    - type: RequestHeaderModifier
      requestHeaderModifier:
        add:
        - name: X-Gateway-Type
          value: "gateway-api-v3"
```

Ключевые отличия от Ingress rules:

- **parentRefs** — явная привязка к Gateway и listener (не `ingressClassName`)
- **sectionName** — выбор конкретного listener (http или https)
- **filters** — нативная модификация запросов вместо аннотаций (`RequestHeaderModifier`, `RequestRedirect`, `URLRewrite`, `RequestMirror`)
- **backendRefs** — явная ссылка на Service вместо вложенного `service.name`

#### NGINX Gateway Fabric

Реализация Gateway API от NGINX. Устанавливается как отдельный контроллер:

- **CRDs**: `https://raw.githubusercontent.com/nginx/nginx-gateway-fabric/v2.5.1/deploy/crds.yaml`
- **Deploy**: `https://raw.githubusercontent.com/nginx/nginx-gateway-fabric/v2.5.1/deploy/nodeport/deploy.yaml`
- **Namespace**: `nginx-gateway`
- **GatewayClass**: `nginx` (controller: `gateway.nginx.org/nginx-gateway-controller`)

Под капотом — тот же NGINX, но управляемый через стандартный Gateway API вместо Ingress. Data plane — NGINX, Control plane — контроллер NGINX Gateway Fabric.

### API Gateway Layer (идентичен V2)

API Gateway на OpenResty полностью идентичен V2: тот же `nginx.conf`, тот же `jwt-validator.lua`, тот же Deployment с 2 репликами.

- **Rate Limiting**: 100 r/s на IP, burst 50, nodelay
- **JWT Auth**: проверка Bearer token, Auth Offloading (X-User-ID, X-User-Role)
- **Canary**: 90/10 через Lua `math.random`

Подробное описание — в [README V2](../v2/README.md).

### Бэкенды (идентичны V2)

- **hello-v1** (Stable): 3 реплики, селектор `app=hello, version=v1`
- **hello-v2-beta** (Canary): 1 реплика, селектор `app=hello, version=v2-beta`

## Предпосылки

Те же, что и для V2, плюс:

- Docker Desktop с запущенным демоном
- minikube с драйвером Docker
- kubectl
- curl
- Доступ к GitHub (для загрузки Gateway API CRDs и NGINX Gateway Fabric)

## Запуск

### Деплой

```powershell
.\deploy.ps1
```

Скрипт выполняет:

1. Проверяет запущен ли minikube
2. Устанавливает Gateway API CRDs (`standard-install.yaml` v1.1.0)
3. Устанавливает NGINX Gateway Fabric v2.5.1 (CRDs + deploy)
4. Собирает 3 Docker-образа и загружает в minikube
5. Удаляет предыдущие ресурсы (включая Gateway, HTTPRoute), применяет все манифесты
6. Ждёт готовности Deployment и проверяет статус Gateway

### Тестирование

```powershell
.\test.ps1
```

Скрипт выполняет 3 теста через `kubectl port-forward` на порт 8890 (HTTPS):

> Важно: port-forward пробрасывает на Service `hello-gateway-nginx`, который создаётся NGINX Gateway Fabric автоматически.

### Test 1: TLS Termination

```powershell
curl.exe -sk https://127.0.0.1:8890/ -H "Host: hello.local" -H "Authorization: Bearer demo-token"
```

Проверяет: HTTPS → NGINX Gateway Fabric (TLS terminate) → API Gateway (JWT check) → Backend. Ожидаемый результат — HTML с `HELLO ASTON V1` или `HELLO ASTON V2-BETA`.

### Test 2: JWT Authentication

**Без токена (ожидаем 401):**

```powershell
curl.exe -sk https://127.0.0.1:8890/ -H "Host: hello.local"
# → {"error": "Missing Authorization header"}
```

**С валидным токеном (ожидаем 200):**

```powershell
curl.exe -sk https://127.0.0.1:8890/ -H "Host: hello.local" -H "Authorization: Bearer demo-token"
# → <html><body><h1>HELLO ASTON V1</h1>...
```

**С невалидным токеном (ожидаем 403):**

```powershell
curl.exe -sk https://127.0.0.1:8890/ -H "Host: hello.local" -H "Authorization: Bearer wrong-token"
# → {"error": "Invalid or expired token"}
```

Допустимые токены для демо: `demo-*`, `valid-*`, `test-token`.

### Test 3: Canary (10% → v2-beta)

```powershell
for ($i = 1; $i -le 20; $i++) {
    curl.exe -sk https://127.0.0.1:8890/ -H "Host: hello.local" -H "Authorization: Bearer demo-token"
}
```

20 запросов распределяются между Stable и Canary. Ожидаемое соотношение ~18:2 (90/10). Пример вывода:

```
[1] STABLE  (v1)
[2] STABLE  (v1)
[3] CANARY  (v2-beta)
...
[20] CANARY  (v2-beta)
```

## Ручное тестирование

```powershell
# Port-forward к Gateway (Service создаётся NGINX Gateway Fabric)
kubectl port-forward svc/hello-gateway-nginx 8890:443

# В другом терминале

# HTTPS с JWT
curl.exe -sk https://127.0.0.1:8890/ -H "Host: hello.local" -H "Authorization: Bearer demo-token"

# Без JWT (401)
curl.exe -sk https://127.0.0.1:8890/ -H "Host: hello.local"

# Проверка статуса Gateway
kubectl get gateway
# NAME            CLASS   ADDRESS          PROGRAMMED   AGE
# hello-gateway   nginx   10.109.138.199   True         5m

# Проверка HTTPRoute
kubectl get httproute
# NAME          HOSTNAMES        PARENTREFS
# hello-route   ["hello.local"]  [{"name":"hello-gateway","sectionName":"https"}]

# Проверка подов
kubectl get pods

# Health check API Gateway напрямую
kubectl port-forward svc/api-gateway 8888:80
curl.exe -s http://127.0.0.1:8888/health
# → {"status":"ok","gateway":"openresty-api-gateway"}
```

## Что дальше (Service Mesh)

V3 — это эволюция точки входа, но не конечная станция. Следующий шаг — Service Mesh (Istio, Linkerd):

| Проблема V3 | Решение Service Mesh |
|---|---|
| mTLS только на границе кластера | mTLS между всеми Pod'ами (zero-trust) |
| Canary на уровне API Gateway (Lua) | Canary на уровне sidecar (TrafficSplit, VirtualService) |
| Rate limiting на уровне API Gateway | Rate limiting на уровне sidecar (per-pod) |
| Наблюдаемость только на API Gateway | Наблюдаемость на каждом hop (distributed tracing) |

Service Mesh — это тема для отдельной статьи. V3 демонстрирует, что переход на Gateway API — это не разрушение существующей архитектуры, а эволюция точки входа при сохранении всего, что работает (API Gateway, бэкенды, конфигурация).
