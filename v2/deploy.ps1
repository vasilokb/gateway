# V2 DEPLOY
Write-Host "========================================" -ForegroundColor Cyan
Write-Host "DEPLOYING V2: INGRESS + API GATEWAY + TLS" -ForegroundColor Cyan
Write-Host "========================================" -ForegroundColor Cyan
Write-Host ""

Write-Host "1. Starting minikube..." -ForegroundColor Yellow
minikube status 2>$null | Out-Null
if ($LASTEXITCODE -ne 0) { minikube start --driver=docker }
Write-Host ""

Write-Host "2. Enabling Ingress addon..." -ForegroundColor Yellow
minikube addons enable ingress 2>$null
Start-Sleep -Seconds 5
Write-Host ""

Write-Host "3. Building images..." -ForegroundColor Yellow
$base = $PSScriptRoot
docker build -t my-hello-app:v1 $base
docker build -t my-hello-app:v2-beta -f "$base\Dockerfile.v2-beta" $base
docker build -t my-api-gateway:v2fix -f "$base\Dockerfile.api-gateway" $base
minikube image load my-hello-app:v1
minikube image load my-hello-app:v2-beta
minikube image load my-api-gateway:v2fix
Write-Host ""

Write-Host "4. Deploying..." -ForegroundColor Yellow
kubectl delete all --all 2>$null
kubectl delete ingress --all 2>$null
kubectl delete secret hello-tls-secret 2>$null
kubectl apply -f "$base\tls-secret.yaml"
kubectl apply -f "$base\app-v1.yaml"
kubectl apply -f "$base\app-v2-beta.yaml"
kubectl apply -f "$base\api-gateway.yaml"
kubectl apply -f "$base\ingress.yaml"
Write-Host ""

Write-Host "5. Waiting for pods..." -ForegroundColor Yellow
kubectl wait --for=condition=Available deployment/hello-v1 --timeout=120s 2>$null
kubectl wait --for=condition=Available deployment/api-gateway --timeout=120s 2>$null
kubectl get pods
Write-Host ""

Write-Host "========================================" -ForegroundColor Green
Write-Host "V2 DEPLOYED with TLS!" -ForegroundColor Green
Write-Host "Next: run test.ps1" -ForegroundColor Cyan
Write-Host "========================================" -ForegroundColor Green
