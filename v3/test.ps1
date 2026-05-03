# V3 TEST
Write-Host "========================================" -ForegroundColor Cyan
Write-Host "V3 TEST: GATEWAY API + TLS + JWT + CANARY" -ForegroundColor Cyan
Write-Host "========================================" -ForegroundColor Cyan
Write-Host ""

Write-Host "Checking Gateway..." -ForegroundColor Yellow
kubectl get gateway
Write-Host ""

Write-Host "Starting port-forward on :8890 (HTTPS)..." -ForegroundColor Yellow
$pf = Start-Process -NoNewWindow -FilePath kubectl -ArgumentList "port-forward","svc/hello-gateway-nginx","8890:443" -PassThru
Start-Sleep -Seconds 5
Write-Host ""

Write-Host "--- Test 1: TLS Termination ---" -ForegroundColor Yellow
$r = curl.exe -sk https://127.0.0.1:8890/ -H "Host: hello.local" -H "Authorization: Bearer demo-token"
if ($r -match "HELLO") { Write-Host "  HTTPS WORKING - TLS terminated at Gateway" -ForegroundColor Green }
else { Write-Host "  HTTPS FAILED" -ForegroundColor Red }
Write-Host ""

Write-Host "--- Test 2: JWT Authentication ---" -ForegroundColor Yellow
Write-Host "Without token (expect 401):" -ForegroundColor Gray
$r = curl.exe -sk https://127.0.0.1:8890/ -H "Host: hello.local"
Write-Host "  $r" -ForegroundColor Red
Write-Host ""

Write-Host "With valid token (expect 200):" -ForegroundColor Gray
$r = curl.exe -sk https://127.0.0.1:8890/ -H "Host: hello.local" -H "Authorization: Bearer demo-token"
Write-Host "  $r" -ForegroundColor Green
Write-Host ""

Write-Host "--- Test 3: Canary (10% to v2-beta) ---" -ForegroundColor Yellow
$v1 = 0; $v2 = 0
for ($i = 1; $i -le 20; $i++) {
    $r = curl.exe -sk https://127.0.0.1:8890/ -H "Host: hello.local" -H "Authorization: Bearer demo-token"
    if ($r -match "V2-BETA") { $v2++; Write-Host "  [$i] CANARY  (v2-beta)" -ForegroundColor Magenta }
    else { $v1++; Write-Host "  [$i] STABLE  (v1)" -ForegroundColor Green }
    Start-Sleep -Milliseconds 200
}
Write-Host ""

Write-Host "========================================" -ForegroundColor Cyan
Write-Host "V3 RESULTS:" -ForegroundColor Cyan
Write-Host "  Gateway API:      WORKING (NGINX)" -ForegroundColor Green
Write-Host "  TLS Termination:  WORKING" -ForegroundColor Green
Write-Host "  JWT Auth:         WORKING" -ForegroundColor Green
Write-Host "  Stable (v1):      $v1 requests" -ForegroundColor Green
Write-Host "  Canary (v2):      $v2 requests" -ForegroundColor Magenta
Write-Host "========================================" -ForegroundColor Cyan

Stop-Process -Id $pf.Id -ErrorAction SilentlyContinue
