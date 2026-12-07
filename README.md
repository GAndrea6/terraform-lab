# Azure Infrastructure (Terraform) + Dockerized App

## Goal

This project provisions the main Azure infrastructure with Terraform (Infrastructure as Code)
and contains a small containerized Node.js application with a CI pipeline.

- A single `terraform apply` creates most of the infrastructure.
- A GitHub Actions workflow tests and builds the application on every push.

## Architecture

### Azure infrastructure

```mermaid
flowchart TD
    RG[Resource Group]
    RG --> NET[Networking: VNet, Subnet, NSG]
    RG --> ST[Storage Account]
    RG --> ACR[Azure Container Registry]
    RG --> MON[Monitoring: Log Analytics + Application Insights]
    RG --> ID[Managed Identity]
    ID -- AcrPull --> ACR
    ID -- Blob Data Contributor --> ST
```

### Delivery pipeline

```mermaid
flowchart TD
    G[GitHub] --> H[GitHub Actions]
    H --> I[Docker build + test]
    I --> J[ACR]
    J --> K[Azure]
```

## Part 1: Terraform infrastructure

### Resources created

| Resource | Terraform name | Purpose |
|---|---|---|
| Resource Group | `azurerm_resource_group.main` | Container for all resources |
| Virtual Network | `azurerm_virtual_network.this` | Private network (10.0.0.0/16) |
| Subnet | `azurerm_subnet.app` | Subnet for the application (10.0.1.0/24) |
| Network Security Group | `azurerm_network_security_group.app` | Firewall rules for the subnet |
| Storage Account | `azurerm_storage_account.this` | File storage (private, TLS 1.2) |
| Blob container | `azurerm_storage_container.data` | Private container named `data` |
| Container Registry (ACR) | `azurerm_container_registry.this` | Stores Docker images |
| Log Analytics Workspace | `azurerm_log_analytics_workspace.this` | Collects logs |
| Application Insights | `azurerm_application_insights.this` | Application monitoring |
| Managed Identity | `azurerm_user_assigned_identity.app` | Identity for the app, no passwords |
| Role assignment AcrPull | `azurerm_role_assignment.acr_pull` | Identity can pull images from ACR |
| Role assignment Blob | `azurerm_role_assignment.storage_blob` | Identity can read/write blobs |
| PostgreSQL Flexible Server | `azurerm_postgresql_flexible_server.this` | Managed database (public access + firewall) |
| Database | `azurerm_postgresql_flexible_server_database.app` | Database `appdb` |
| Firewall rule | `azurerm_postgresql_flexible_server_firewall_rule.my_ip` | Allows only my IP |
| Random password | `random_password.db` | Generated admin password |
| Key Vault | `azurerm_key_vault.this` | Stores secrets |
| Key Vault secret | `azurerm_key_vault_secret.db_password` | `db-password` |

### Modules

Each module has `variables.tf` (inputs), `main.tf` (resources) and `outputs.tf` (outputs):
`networking`, `storage`, `acr`, `monitoring`.

### Variables

| Variable | Description | Default |
|---|---|---|
| `subscription_id` | Azure subscription ID | none (required) |
| `project_name` | Short project name (lowercase letters and numbers) | `lab23` |
| `environment` | Environment name | `dev` |
| `location` | Azure region | `northeurope` |

Real values go in `terraform.tfvars` (not committed):

```hcl
subscription_id = "YOUR-SUBSCRIPTION-ID"
location        = "northeurope"
```

### Outputs

| Output | Description |
|---|---|
| `resource_group_name` | Name of the Resource Group |
| `vnet_id` | ID of the Virtual Network |
| `storage_account_name` | Name of the Storage Account |
| `acr_login_server` | Address of the Container Registry |
| `log_analytics_workspace_id` | ID of the Log Analytics workspace |
| `app_identity_client_id` | Client ID of the Managed Identity |

### Prerequisites

- Terraform 1.5 or newer
- Azure CLI
- An Azure subscription

### How to use

```
az login
az account show --query id -o tsv
terraform init
terraform fmt -recursive
terraform validate
terraform plan -out=tfplan
terraform apply tfplan
```

To delete everything and avoid costs:

```
terraform destroy
```

### Security notes

- The Storage Account is private (no public blob access) and requires TLS 1.2.
- ACR admin user is disabled; access uses a Managed Identity with the `AcrPull` role.
- No passwords or secrets are stored in the code.
- `terraform.tfvars`, `.env` and `*.tfstate` files are in `.gitignore` and are not committed.

### Manual actions in the Azure portal

None. All resources were created with Terraform.

Note: the region `westeurope` was rejected by Azure ("region not accepting new
customers"), so the project uses `northeurope`.

## Part 2: Application

A small Node.js web service, packaged with Docker.

### Endpoints

| Endpoint | Response |
|---|---|
| `/` | Welcome message with the app name and environment |
| `/health` | `OK` (used for health checks) |
| `/version` | JSON with name, version and environment |

### Configuration (environment variables)

| Variable | Description | Default |
|---|---|---|
| `APP_ENV` | Environment (`development`, `staging`, `production`) | `development` |
| `PORT` | Port the server listens on | `3000` |
| `LOG_LEVEL` | `error`, `warn`, `info` or `debug` | `info` |
| `APP_NAME` | Application name | `final-project` |
| `APP_VERSION` | Overrides the version from `package.json` | from `package.json` |

No sensitive values are stored in the code. Copy `.env.example` to `.env` for local
configuration; `.env` is ignored by Git. Real secrets belong in `.env` locally and in
GitHub Secrets in CI.

### Logging and error handling

- Logs are written to stdout as JSON, one line per event.
- Unexpected errors return `500`, unknown paths return `404`, non-GET methods return `405`.
- The server shuts down cleanly on `SIGTERM`.

### Run locally

```
npm test
npm start
curl http://localhost:3000/health
```

### Run with Docker

```
docker build -t mia-app .
docker run -d -p 3000:3000 --env-file .env mia-app
curl http://localhost:3000/health
```

Expected response: `OK`

### Continuous integration

On every push, GitHub Actions (`.github/workflows/ci.yml`) runs:

1. **Checkout**: downloads the code
2. **Setup**: installs Node.js 20
3. **Test**: runs `npm test`
4. **Docker build**: builds the image
5. **Test container**: starts the container and checks `/health` and `/version` with `curl`

## Part 3: Database and secret management

The application stores notes in **Azure Database for PostgreSQL Flexible Server**.

```mermaid
flowchart LR
    APP[Application] -->|TLS| DB[(PostgreSQL)]
    KV[Key Vault] -. db-password .-> APP
    FW{Firewall: my IP only} --- DB
    ID[Managed Identity] -- read secrets --> KV
```

### New endpoints

| Endpoint | Description |
|---|---|
| `GET /health/db` | `{"database":"ok"}` if the database answers, `503` otherwise |
| `GET /notes` | Last 50 notes |
| `POST /notes` | Creates a note, body: `{"text":"..."}` |

`/health` stays independent from the database, so a database problem does not make
the application look dead.

### Design decisions

| Topic | Decision |
|---|---|
| Connection string | Split into environment variables (`DB_HOST`, `DB_PORT`, `DB_NAME`, `DB_USER`, `DB_SSL`, `DB_PASSWORD`) so only the password is secret |
| Authentication | Password authentication. Microsoft Entra ID with the Managed Identity would remove the password completely (next step) |
| Credentials | The admin password is generated by Terraform (`random_password`). Nobody types it and it is never in the code |
| Secret management | The password is stored in **Azure Key Vault** (`db-password`). The Managed Identity can read it, I can manage it. Locally it lives in `.env`, which is ignored by Git |
| Firewall | One rule: only my public IP (`my_ip`) can reach the server |
| Public vs private access | Public access protected by the firewall, to keep the lab simple and cheap. In production the server should use private access (VNet integration + private DNS), chosen at creation time |
| Encryption in transit | TLS is required by the server (`DB_SSL=true`). The lab does not verify the server certificate; production should |
| SQL injection | Queries use parameters (`$1`), never string concatenation |

### Security notes

- No password in the code, in the README or in Git.
- The Terraform state file contains the generated password in plain text. It is local and
  ignored by Git. In production the state should live in a private, encrypted remote backend.
- `.env` and `terraform.tfvars` are ignored by Git.

### Configuration

| Variable | Description |
|---|---|
| `DB_HOST` | Database address (`terraform output database_fqdn`) |
| `DB_PORT` | Port, default `5432` |
| `DB_NAME` | Database name, default `appdb` |
| `DB_USER` | Admin login (`dbadmin`) |
| `DB_SSL` | `true` to use TLS (required by Azure) |
| `DB_PASSWORD` | **Secret.** Read from Key Vault: `az keyvault secret show --vault-name <name> --name db-password --query value -o tsv` |

### Run locally with the database

1. `terraform apply` (set `my_ip` in `terraform.tfvars`)
2. Fill `.env` with the values above
3. `npm run start:local`
4. `curl http://localhost:3000/health/db`

### Manual actions in the Azure portal

None. Database, firewall rule and Key Vault were created with Terraform.

## Part 4: Security hardening

### Audit

- Searched the repository for `password`, `secret`, `token`, `key` and `connection string`:
  every match is a variable name, a documentation text or an empty template value.
- Searched for known credential formats (GitHub tokens, storage account keys,
  private keys, connection URLs): no matches.
- `.env`, `terraform.tfvars` and `terraform.tfstate` are ignored by Git and were
  never committed (checked in the full history).
- `npm audit`: no known vulnerabilities.

### Controls

| Control | How it is applied |
|---|---|
| RBAC | Key Vault uses Azure RBAC instead of access policies |
| Least privilege | I am `Key Vault Secrets Officer`; the app identity is only `Key Vault Secrets User` (read-only). The CI token is `contents: read` |
| Managed Identity | The app identity has `AcrPull` on ACR and read access to secrets, no password |
| Key Vault | Database password generated by Terraform and stored as a secret |
| NSG | Only HTTPS (443) allowed from Internet; SSH and RDP denied from Internet |
| HTTPS / TLS | Storage requires HTTPS; PostgreSQL requires TLS; Key Vault and ACR are HTTPS only |
| Passwords / tokens / keys in Git | None. `.gitignore` covers `.env`, `*.tfvars`, `*.tfstate`, `*.pem`, `*.pfx`, `*.key` |
| Secrets outside the repository | Key Vault, local `.env`, GitHub Secrets if needed in CI |
| ACR | Admin user disabled, access through identity only |
| GitHub | Secret scanning runs automatically on public repositories; no setting to enable. I also did a manual audit (`git grep`, history search) |

### Public access

| Resource | Exposure | Why |
|---|---|---|
| PostgreSQL | Public endpoint, firewall allows only my IP | Lab simplicity. Production: private access |
| Key Vault | Public endpoint, Entra authentication + RBAC required | Network restriction risks locking me out when my IP changes |
| Storage Account | Public endpoint, no anonymous blob access, HTTPS only | Network rules are a next step |
| ACR | Public endpoint (Basic SKU cannot restrict the network) | Needs the Premium SKU for private access |

### Known limitations

- The application runs locally over HTTP. Once deployed on Azure, HTTPS must be enforced
  at the ingress.
- The Terraform state contains the generated password. It is local and not committed.
  In production it belongs in a private, encrypted remote backend.
- Key Vault purge protection is off to allow `terraform destroy` in the lab.
- Database authentication still uses a password; Microsoft Entra authentication would remove it.

## Part 5: Monitoring

### Components

| Component | Purpose |
|---|---|
| Azure Monitor | Metrics, logs and alerts |
| Log Analytics workspace | Central log storage, queried with KQL |
| Application Insights | Requests, failures, response time and dependencies of the app |
| Diagnostic settings | Key Vault audit logs and PostgreSQL logs sent to Log Analytics |
| Action group + metric alerts | Email notification when something goes wrong |

### Alerts

| Alert | Condition |
|---|---|
| Failed requests | More than 3 failed requests in 5 minutes |
| Slow responses | Average response time above 1000 ms over 5 minutes |

### How to tell "down" from "slow"

| Symptom | Conclusion |
|---|---|
| `/health` fails or no telemetry arrives | The application is down |
| Many requests with `Success == false` | Up but failing (application error) |
| Requests succeed but `DurationMs` is high | Slow |
| `/health` fast, `/health/db` slow | The database is the bottleneck |

### Testing

Test endpoints `/error` and `/slow` exist only when `ENABLE_TEST_ENDPOINTS=true` (local
`.env`). They are disabled by default and must never be enabled in production. Traffic,
errors and slow requests were generated with `curl`, and results were checked in
Application Insights and with KQL queries in Log Analytics.

### Not covered yet

CPU, memory and container logs require the application to run on Azure Container
Apps; today it runs locally.

## Project structure

| File | Purpose |
|---|---|
| `providers.tf`, `variables.tf`, `main.tf`, `outputs.tf` | Terraform root configuration |
| `modules/` | Terraform modules (networking, storage, acr, monitoring) |
| `.terraform.lock.hcl` | Locked provider versions |
| `index.js` | Node.js web service |
| `test.js` | Automated tests for the endpoints |
| `package.json` | App metadata and scripts |
| `Dockerfile` | Builds the application image |
| `.dockerignore` | Files excluded from the image |
| `.env.example` | Template for environment variables |
| `.github/workflows/ci.yml` | CI pipeline |
| `db.js` | Database access (PostgreSQL, parameterized queries) |
| `modules/database`, `modules/keyvault` | Terraform modules for PostgreSQL and Key Vault |

## Checklist

### Day 23: Terraform

- [x] IaC
- [x] Variables
- [x] Outputs
- [x] Modules where useful (`networking`, `storage`, `acr`, `monitoring`, `database`, `keyvault`)
- [x] README

### Day 24: Application

- [x] Endpoints `/`, `/health`, `/version`
- [x] Logging (JSON, configurable level)
- [x] Error handling (`404`, `405`, `413`, `500`, `503`)
- [x] Environment variables (`APP_ENV`, `PORT`, `LOG_LEVEL`, ...)
- [x] External configuration (`.env`, `.env.example`)
- [x] No sensitive values in the code
- [x] Test `curl /health` returns `OK`

### Day 25: Database / persistence

- [x] Database chosen: Azure Database for PostgreSQL Flexible Server
- [x] Persistence: notes survive application restarts (`/notes`)
- [x] Connection string split into environment variables (`DB_*`)
- [x] Authentication: admin user with a generated password
- [x] Firewall: only my public IP is allowed
- [x] Public vs private access documented (public + firewall for the lab, private for production)
- [x] Credentials generated by Terraform (`random_password`), never written by hand
- [x] Secret management: password stored in Azure Key Vault, local copy in `.env` (ignored by Git)
- [x] No `password = "..."` anywhere in the code
- [x] Database health check (`/health/db`)

### Day 26: Security hardening

- [x] RBAC (Key Vault)
- [x] Least privilege (separate roles, read-only identity, restricted CI token)
- [x] Managed Identity
- [x] Key Vault
- [~] HTTPS (managed services enforce it; the local app is HTTP until deployed on Azure)
- [x] NSG with explicit rules
- [x] No password in the code
- [x] No token in Git
- [x] No access key in Git
- [~] Public access reduced (database restricted to my IP; other services documented)
- [x] Secrets outside the repository

### Day 27: Monitoring

- [x] Azure Monitor (alerts, diagnostic settings)
- [x] Log Analytics
- [x] Application Insights
- [x] Alerts (application errors, slow responses)
- [x] Requests, errors and response time monitored
- [x] Traffic and errors generated, logs verified
- [~] CPU, memory and container logs (need the app on Azure Container Apps)