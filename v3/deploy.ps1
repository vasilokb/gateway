# V3 DEPLOY
Write-Host "========================================" -ForegroundColor Cyan
Write-Host "DEPLOYING V3: GATEWAY API + API GATEWAY + TLS" -ForegroundColor Cyan
Write-Host "========================================" -ForegroundColor Cyan
Write-Host ""

Write-Host "1. Starting minikube..." -ForegroundColor Yellow
minikube status 2>$null | Out-Null
if ($LASTEXITCODE -ne 0) { minikube start --driver=docker }
Write-Host ""

Write-Host "2. Installing Gateway API CRDs..." -ForegroundColor Yellow
kubectl apply -f https://github.com/kubernetes-sigs/gateway-api/releases/download/v1.1.0/standard-install.yaml
Write-Host ""

Write-Host "3. Installing NGINX Gateway Fabric..." -ForegroundColor Yellow
kubectl apply --server-side -f https://raw.githubusercontent.com/nginx/nginx-gateway-fabric/v2.5.1/deploy/crds.yaml
kubectl create namespace nginx-gateway 2>$null
kubectl apply -f https://raw.githubusercontent.com/nginx/nginx-gateway-fabric/v2.5.1/deploy/nodeport/deploy.yaml
Start-Sleep -Seconds 15
kubectl wait --for=condition=Available deployment/nginx-gateway -n nginx-gateway --timeout=120s 2>$null
Write-Host ""

Write-Host "4. Building images..." -ForegroundColor Yellow
$base = $PSScriptRoot
docker build -t my-hello-app:v1 $base
docker build -t my-hello-app:v2-beta -f "$base\Dockerfile.v2-beta" $base
docker build -t my-api-gateway:v2fix -f "$base\Dockerfile.api-gateway" $base
minikube image load my-hello-app:v1
minikube image load my-hello-app:v2-beta
minikube image load my-api-gateway:v2fix
Write-Host ""

Write-Host "5. Deploying..." -ForegroundColor Yellow
kubectl delete all --all 2>$null
kubectl delete gateway --all 2>$null
kubectl delete httproute --all 2>$null
kubectl delete secret hello-tls-secret 2>$null
kubectl apply -f "$base\tls-secret.yaml"
kubectl apply -f "$base\app-v1.yaml"
kubectl apply -f "$base\app-v2-beta.yaml"
kubectl apply -f "$base\api-gateway.yaml"
kubectl apply -f "$base\gateway.yaml"
kubectl apply -f "$base\httproute.yaml"
Write-Host ""

Write-Host "6. Waiting..." -ForegroundColor Yellow
kubectl wait --for=condition=Available deployment/hello-v1 --timeout=120s 2>$null
kubectl wait --for=condition=Available deployment/api-gateway --timeout=120s 2>$null
Start-Sleep -Seconds 10
kubectl get pods
kubectl get gateway
Write-Host ""

Write-Host "========================================" -ForegroundColor Green
Write-Host "V3 DEPLOYED with TLS!" -ForegroundColor Green
Write-Host "Next: run test.ps1" -ForegroundColor Cyan
Write-Host "========================================" -ForegroundColor Green
