```powershell
# Requires: Azure CLI, kubectl, helm installed
$ErrorActionPreference = "Stop"

Write-Output "============================================="
Write-Output "  AI Self-Healing CI/CD - Azure Full Setup"
Write-Output "============================================="

# Configuration
$RESOURCE_GROUP = "ai-selfheal-rg"
$LOCATION = "eastus"
$AKS_CLUSTER = "selfheal-aks"
$ACR_NAME = "selfhealacr2026"
$NODE_COUNT = 1
$NODE_SIZE = "Standard_B2s"

Write-Output ""
Write-Output "[1/8] Creating Resource Group..."
az group create --name $RESOURCE_GROUP --location $LOCATION | Out-Null
Write-Output "  ✅ Resource group created"

Write-Output ""
Write-Output "[2/8] Creating Container Registry (ACR)..."
az acr create --resource-group $RESOURCE_GROUP --name $ACR_NAME --sku Basic | Out-Null
Write-Output "  ✅ ACR created"

Write-Output ""
Write-Output "[3/8] Creating AKS Cluster (this takes 5-10 minutes)..."
az aks create `
  --resource-group $RESOURCE_GROUP `
  --name $AKS_CLUSTER `
  --node-count $NODE_COUNT `
  --node-vm-size $NODE_SIZE `
  --attach-acr $ACR_NAME `
  --generate-ssh-keys `
  --enable-managed-identity `
  | Out-Null
Write-Output "  ✅ AKS cluster created"

Write-Output ""
Write-Output "[4/8] Getting cluster credentials..."
az aks get-credentials --resource-group $RESOURCE_GROUP --name $AKS_CLUSTER --overwrite-existing
Write-Output "  ✅ kubectl configured"

Write-Output ""
Write-Output "[5/8] Building and pushing app image to ACR..."
az acr build --registry $ACR_NAME --image selfheal-app:v1 --file Dockerfile .
Write-Output "  ✅ App image pushed to ACR"

Write-Output ""
Write-Output "[6/8] Deploying app to AKS..."
kubectl apply -f k8s/namespace.yaml
kubectl apply -f k8s/deployment.yaml
kubectl apply -f k8s/service.yaml

Write-Output "  Waiting for pods to be ready..."
kubectl wait --for=condition=ready pod -l app=selfheal-app -n selfheal --timeout=120s
Write-Output "  ✅ App deployed with 2 replicas"

Write-Output ""
Write-Output "[7/8] Installing ArgoCD..."

# Create namespace (ignore error if exists)
kubectl create namespace argocd 2>$null

kubectl apply -n argocd -f https://raw.githubusercontent.com/argoproj/argo-cd/stable/manifests/install.yaml

Write-Output "  Waiting for ArgoCD to be ready..."
kubectl wait --for=condition=available deployment/argocd-server -n argocd --timeout=300s

kubectl patch svc argocd-server -n argocd -p '{"spec": {"type": "LoadBalancer"}}'
kubectl apply -f k8s/argocd-app.yaml

# Decode ArgoCD password
$ARGOCD_PASS = kubectl -n argocd get secret argocd-initial-admin-secret `
  -o jsonpath="{.data.password}" | ForEach-Object {
    [System.Text.Encoding]::UTF8.GetString([System.Convert]::FromBase64String($_))
  }

Write-Output "  ✅ ArgoCD installed"

Write-Output ""
Write-Output "[8/8] Installing Prometheus & Grafana..."

# Add helm repo (ignore if exists)
helm repo add prometheus-community https://prometheus-community.github.io/helm-charts 2>$null

helm repo update

helm install prometheus prometheus-community/kube-prometheus-stack `
  --namespace monitoring --create-namespace `
  --set grafana.adminPassword=admin123 `
  --set grafana.service.type=LoadBalancer `
  --set prometheus.service.type=LoadBalancer `
  --wait --timeout 5m

Write-Output "  ✅ Prometheus & Grafana installed"

Write-Output ""
Write-Output "============================================="
Write-Output "  SETUP COMPLETE! Getting all URLs..."
Write-Output "============================================="
Write-Output ""

Start-Sleep -Seconds 30

function Get-ServiceIP($name, $namespace) {
    try {
        return kubectl get svc $name -n $namespace -o jsonpath='{.status.loadBalancer.ingress[0].ip}'
    } catch {
        return "pending"
    }
}

$APP_IP = Get-ServiceIP "selfheal-app" "selfheal"
$ARGOCD_IP = Get-ServiceIP "argocd-server" "argocd"
$GRAFANA_IP = Get-ServiceIP "prometheus-grafana" "monitoring"
$PROM_IP = Get-ServiceIP "prometheus-kube-prometheus-prometheus" "monitoring"

Write-Output "  APP:        http://$APP_IP"
Write-Output "  APP HEALTH: http://$APP_IP/health"
Write-Output "  APP DATA:   http://$APP_IP/api/data"
Write-Output ""

Write-Output "  ARGOCD:     https://$ARGOCD_IP"
Write-Output "  ARGOCD USER: admin"
Write-Output "  ARGOCD PASS: $ARGOCD_PASS"
Write-Output ""

Write-Output "  GRAFANA:    http://$GRAFANA_IP"
Write-Output "  GRAFANA USER: admin"
Write-Output "  GRAFANA PASS: admin123"
Write-Output ""

Write-Output "  PROMETHEUS: http://$PROM_IP`:9090"
Write-Output ""

Write-Output "  AZURE PORTAL: https://portal.azure.com"
Write-Output ""

Write-Output "============================================="
Write-Output "  All done! If any IP shows 'pending',"
Write-Output "  wait 2 min and run:"
Write-Output "  kubectl get svc --all-namespaces"
Write-Output "============================================="
```
