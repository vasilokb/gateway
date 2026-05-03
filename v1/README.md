# Версия 1: Классический Ingress-стек

> Базовая отказоустойчивость: Ingress → Service → Pods

## Суть

V1 — это минимально жизнеспособный вариант входного трафика в Kubernetes. Один Ingress-контроллер принимает внешние HTTPS-запросы, терминирует TLS и маршрутизирует их на ClusterIP Service, который балансирует нагрузку между тремя репликами приложения.

Никакого API Gateway, никакой аутентификации, никакой канарейки — просто «запрос пришёл, запрос ушёл». Именно с такой архитектуры начинают 90% проектов, и именно её ограничения заставляют переходить к V2 и V3.

## Архитектура

```
Клиент ──HTTPS──► Ingress Controller (NGINX)
                      │  TLS termination
                      │  Host: hello.local → hello-service
                      ▼
                 Service (ClusterIP :80)
                      │  Round Robin
              ┌───────┼───────┐
              ▼       ▼       ▼
           Pod-1    Pod-2    Pod-3
         (hello-v1 replicas: 3)
```

## Структура файлов

| Файл | Kind | Назначение |
|---|---|---|
| `Dockerfile` | — | Образ `nginx:alpine`, генерирует HTML с `hostname` для визуализации балансировки |
| `app.yaml` | Deployment + Service | 3 реплики + ClusterIP-сервис с селектором `app: hello` |
| `ingress.yaml` | Ingress | L7-маршрут: `hello.local/` → `hello-service:80`, TLS, редирект HTTP→HTTPS |
| `tls-secret.yaml` | Secret | Самоподписанный сертификат для `hello.local` |
| `deploy.ps1` | — | Автоматический деплой: minikube → build → apply → wait |
| `test.ps1` | — | Автоматическое тестирование: TLS, redirect, балансировка, self-healing |
| `deployment.puml` | — | PlantUML-диаграмма архитектуры с SA-терминологией |

## Компоненты

### Ingress Controller

Используется встроенный minikube-аддон `ingress` на базе NGINX Ingress Controller. Это стандартный контроллер для большинства on-premise и локальных Kubernetes-кластеров.

Ingress-объект декларативно описывает правила маршрутизации:

- **Host-based routing**: запросы с заголовком `Host: hello.local` направляются на `hello-service`
- **TLS termination**: сертификат из Secret `hello-tls-secret`, протокол HTTPS на порту 443
- **HTTP→HTTPS redirect**: аннотация `ssl-redirect: "true"` автоматически отвечает 308 на HTTP-запросы
- **Backend protocol**: `backend-protocol: "HTTP"` — трафик к подам идёт по HTTP (TLS терминируется на Ingress)

### Service

ClusterIP-сервис — единственная точка входа для подов. Обеспечивает:

- **L4 Round Robin** — запросы по очереди распределяются между подами
- **Health Checks** — неработающие поды автоматически исключаются из балансировки
- **Stable IP** — приложение не знает реальных IP подов, работает через виртуальный IP сервиса

### Deployment

Реплики управляются Deployment-контроллером:

- **Replicas: 3** — гарантирует наличие трёх экземпляров
- **RollingUpdate** — стратегия обновления по умолчанию (maxUnavailable 25%, maxSurge 25%)
- **Self-healing** — если Pod удалён или упал, Deployment автоматически создаёт новый

### Приложение

Dockerfile на базе `nginx:alpine` с entrypoint-скриптом, который при старте генерирует HTML-страницу вида:

```html
<html><body><h1>HELLO ASTON V1</h1><p>Pod: hello-v1-6d55d55974-bdmgr</p></body></html>
```

Hostname в выводе позволяет визуально определить, какой Pod обслужил запрос — это ключевой инструмент для демонстрации Round Robin и self-healing.

## Предпосылки

- [Docker Desktop](https://www.docker.com/products/docker-desktop/) с запущенным демоном
- [minikube](https://minikube.sigs.k8s.io/docs/start/) с драйвером Docker
- [kubectl](https://kubernetes.io/docs/tasks/tools/)
- [curl](https://curl.se/) (в Windows входит в состав PowerShell / Git Bash)

## Запуск

### Деплой

```powershell
.\deploy.ps1
```

Скрипт выполняет:

1. Проверяет запущен ли minikube (запускает при необходимости)
2. Включает Ingress-аддон
3. Собирает Docker-образ `my-hello-app:v1` и загружает в minikube
4. Удаляет предыдущие ресурсы, применяет `tls-secret.yaml`, `app.yaml`, `ingress.yaml`
5. Ждёт готовности Deployment

### Тестирование

```powershell
.\test.ps1
```

Скрипт выполняет 4 теста через `kubectl port-forward` на порт 8443:

### Test 1: TLS Termination

```powershell
curl.exe -sk https://127.0.0.1:8443/ -H "Host: hello.local"
```

Проверяет, что HTTPS-запрос доходит до приложения. Флаг `-k` необходим — сертификат самоподписанный. Ожидаемый результат — HTML с `HELLO ASTON V1`.

### Test 2: HTTP → HTTPS Redirect

```powershell
curl.exe -s -o NUL -w "%{http_code}" http://127.0.0.1:8443/ -H "Host: hello.local"
```

Проверяет, что HTTP-запрос перенаправляется на HTTPS (код 308). При port-forward на HTTPS-порт этот тест может вернуть 400 вместо 308 — это нормально, так как порт принимает только HTTPS.

### Test 3: Load Balancing

```powershell
for ($i = 1; $i -le 10; $i++) {
    curl.exe -sk https://127.0.0.1:8443/ -H "Host: hello.local"
}
```

10 последовательных запросов должны распределиться между тремя Pod'ами. В выводе будут чередоваться разные hostname:

```
[1] Pod: hello-v1-6d55d55974-bdmgr
[2] Pod: hello-v1-6d55d55974-m7nzr
[3] Pod: hello-v1-6d55d55974-gpdtl
...
```

### Test 4: Self-healing

```powershell
kubectl delete pod <pod-name> --force --grace-period=0
Start-Sleep -Seconds 3
curl.exe -sk https://127.0.0.1:8443/ -H "Host: hello.local"
```

Удаляется один Pod, и через 3 секунды сервис продолжает отвечать. Deployment автоматически создаёт новый Pod взамен удалённого.

## Ручное тестирование

Если нужно проверить вручную, без скрипта:

```powershell
# Запуск port-forward
kubectl port-forward -n ingress-nginx svc/ingress-nginx-controller 8443:443

# В другом терминале — HTTPS-запрос
curl.exe -sk https://127.0.0.1:8443/ -H "Host: hello.local"

# Проверка подов
kubectl get pods -l app=hello

# Удаление пода для проверки self-healing
kubectl delete pod <pod-name> --force --grace-period=0
```

## Проблемы V1 (почему нужен переход к V2)

| Проблема | Следствие |
|---|---|
| Нет аутентификации | Любой запрос проходит до приложения |
| Нет rate limiting | Приложение уязвимо к DDoS |
| Нет канареечных деплоев | Обновление — всегда 100% трафика |
| Нет логирования на уровне шлюза | Нет метрик, нет observability |
| Бизнес-логика в приложении | Аутентификация, валидация — всё дублируется в каждом сервисе |
| Vendor lock-in на Ingress | Аннотации `nginx.ingress.kubernetes.io/*` привязаны к NGINX Ingress Controller |

V2 решает эти проблемы добавлением слоя API Gateway на OpenResty.
