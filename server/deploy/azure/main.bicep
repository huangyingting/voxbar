// VoxBar Cloud on Azure Container Apps: one environment (staging or
// production) with its logs, Postgres, the status file share and the app.
// See docs/OPERATIONS.md › Continuous deployment for how to deploy it and
// how CI rolls new images out. CI checks it with `az bicep build`.
//
//   az deployment group create -g <resource group> \
//     -f server/deploy/azure/main.bicep -p server/deploy/azure/<env>.bicepparam

@description('staging or production; part of every resource name.')
@allowed(['staging', 'production'])
param environmentName string

param location string = resourceGroup().location

@description('The server image; CI moves it to each release with `az containerapp update`.')
param image string = 'ghcr.io/huangyingting/voxbar-server:latest'

@description('Models config inside the image (server/config).')
param modelsConfig string = '/config/models.yaml'

@description('At least 32 random characters.')
@secure()
param jwtSecret string

@description('Postgres administrator password.')
@secure()
param postgresPassword string

@description('Bearer token for /metrics; empty turns /metrics off.')
@secure()
param metricsToken string = ''

@description('Model provider keys by environment variable name, e.g. {"OPENAI_API_KEY": "sk-…"}. Azure OpenAI with Entra ID needs none: grant the managed identity (output identityPrincipalId) "Cognitive Services OpenAI User".')
@secure()
param modelKeys object = {}

@secure()
param stripeSecretKey string = ''

@secure()
param stripeWebhookSecret string = ''

param stripePricePro string = ''

@description('Public address the app talks to (for Stripe return URLs).')
param publicUrl string = ''

param minReplicas int = 1
param maxReplicas int = 3

var name = 'voxbar-${environmentName}'
var suffix = uniqueString(resourceGroup().id, environmentName)
var postgresAdmin = 'voxbar'
var databaseName = 'voxbar'

resource logs 'Microsoft.OperationalInsights/workspaces@2023-09-01' = {
  name: '${name}-logs'
  location: location
  properties: {
    sku: { name: 'PerGB2018' }
    // docs/legal/privacy.md promises logs are kept no longer than 30 days.
    retentionInDays: 30
  }
}

resource identity 'Microsoft.ManagedIdentity/userAssignedIdentities@2023-01-31' = {
  name: '${name}-id'
  location: location
}

resource postgres 'Microsoft.DBforPostgreSQL/flexibleServers@2023-12-01-preview' = {
  name: '${name}-pg-${suffix}'
  location: location
  sku: {
    name: environmentName == 'production' ? 'Standard_B2s' : 'Standard_B1ms'
    tier: 'Burstable'
  }
  properties: {
    version: '16'
    administratorLogin: postgresAdmin
    administratorLoginPassword: postgresPassword
    storage: { storageSizeGB: 32, autoGrow: 'Enabled' }
    // Point-in-time restore for the runbook's restore playbook.
    backup: { backupRetentionDays: environmentName == 'production' ? 30 : 7, geoRedundantBackup: 'Disabled' }
    highAvailability: { mode: 'Disabled' }
  }

  resource db 'databases' = {
    name: databaseName
  }

  // Container Apps reach it over Azure's network; for private networking
  // put both in a virtual network instead.
  resource azure 'firewallRules' = {
    name: 'AllowAzureServices'
    properties: { startIpAddress: '0.0.0.0', endIpAddress: '0.0.0.0' }
  }
}

// The status file (notice, minimum app version) lives on a file share the
// app mounts; edit it there and the server picks it up within seconds.
resource storage 'Microsoft.Storage/storageAccounts@2023-05-01' = {
  name: take('voxbar${environmentName == 'production' ? 'prod' : 'stg'}${suffix}', 24)
  location: location
  kind: 'StorageV2'
  sku: { name: 'Standard_LRS' }
  properties: {
    minimumTlsVersion: 'TLS1_2'
    allowBlobPublicAccess: false
  }

  resource files 'fileServices' = {
    name: 'default'

    resource share 'shares' = {
      name: 'voxbar-status'
      properties: { shareQuota: 1 }
    }
  }
}

resource environment 'Microsoft.App/managedEnvironments@2024-03-01' = {
  name: '${name}-env'
  location: location
  properties: {
    appLogsConfiguration: {
      destination: 'log-analytics'
      logAnalyticsConfiguration: {
        customerId: logs.properties.customerId
        sharedKey: logs.listKeys().primarySharedKey
      }
    }
  }

  resource statusShare 'storages' = {
    name: 'status'
    properties: {
      azureFile: {
        accountName: storage.name
        accountKey: storage.listKeys().keys[0].value
        shareName: 'voxbar-status'
        accessMode: 'ReadOnly'
      }
    }
  }
}

var databaseUrl = 'postgres://${postgresAdmin}:${uriComponent(postgresPassword)}@${postgres.properties.fullyQualifiedDomainName}:5432/${databaseName}?sslmode=require'

var keySecrets = [for k in items(modelKeys): {
  name: toLower(replace(k.key, '_', '-'))
  value: k.value
}]
var keyEnv = [for k in items(modelKeys): {
  name: k.key
  secretRef: toLower(replace(k.key, '_', '-'))
}]

resource app 'Microsoft.App/containerApps@2024-03-01' = {
  name: name
  location: location
  identity: {
    type: 'UserAssigned'
    userAssignedIdentities: { '${identity.id}': {} }
  }
  properties: {
    managedEnvironmentId: environment.id
    configuration: {
      ingress: {
        external: true
        targetPort: 8080
        transport: 'auto'
        allowInsecure: false
      }
      secrets: concat([
        { name: 'jwt-secret', value: jwtSecret }
        { name: 'database-url', value: databaseUrl }
        { name: 'metrics-token', value: empty(metricsToken) ? 'unset' : metricsToken }
        { name: 'stripe-secret-key', value: empty(stripeSecretKey) ? 'unset' : stripeSecretKey }
        { name: 'stripe-webhook-secret', value: empty(stripeWebhookSecret) ? 'unset' : stripeWebhookSecret }
      ], keySecrets)
    }
    template: {
      containers: [
        {
          name: 'voxbar-server'
          image: image
          resources: { cpu: json('0.5'), memory: '1Gi' }
          env: concat([
            { name: 'VOXBAR_JWT_SECRET', secretRef: 'jwt-secret' }
            { name: 'VOXBAR_DATABASE_URL', secretRef: 'database-url' }
            { name: 'VOXBAR_TRUST_PROXY', value: '1' }
            { name: 'VOXBAR_MODELS_CONFIG', value: modelsConfig }
            { name: 'VOXBAR_STATUS_FILE', value: '/status/status.json' }
            // DefaultAzureCredential uses this identity (Azure OpenAI via Entra ID).
            { name: 'AZURE_CLIENT_ID', value: identity.properties.clientId }
          ], empty(metricsToken) ? [] : [
            { name: 'VOXBAR_METRICS_TOKEN', secretRef: 'metrics-token' }
          ], empty(stripeSecretKey) ? [] : [
            { name: 'STRIPE_SECRET_KEY', secretRef: 'stripe-secret-key' }
            { name: 'STRIPE_WEBHOOK_SECRET', secretRef: 'stripe-webhook-secret' }
            { name: 'STRIPE_PRICE_PRO', value: stripePricePro }
          ], empty(publicUrl) ? [] : [
            { name: 'VOXBAR_PUBLIC_URL', value: publicUrl }
          ], keyEnv)
          volumeMounts: [
            { volumeName: 'status', mountPath: '/status' }
          ]
          probes: [
            {
              type: 'Liveness'
              httpGet: { path: '/healthz', port: 8080 }
              periodSeconds: 10
            }
            {
              type: 'Readiness'
              httpGet: { path: '/readyz', port: 8080 }
              periodSeconds: 5
            }
          ]
        }
      ]
      volumes: [
        { name: 'status', storageType: 'AzureFile', storageName: 'status' }
      ]
      scale: {
        minReplicas: minReplicas
        maxReplicas: maxReplicas
        rules: [
          { name: 'http', http: { metadata: { concurrentRequests: '50' } } }
        ]
      }
    }
  }
  dependsOn: [
    environment::statusShare
    postgres::db
    postgres::azure
  ]
}

output url string = 'https://${app.properties.configuration.ingress.fqdn}'
output containerAppName string = app.name
output identityPrincipalId string = identity.properties.principalId
output statusShare string = '${storage.name}/voxbar-status'
