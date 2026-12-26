# AWS pilot: specification and deployment runbook

**Status:** Preliminary. Nothing is provisioned. The owner approves the design,
runs every `apply` and holds every credential.

This implements the EC2 direction of #97-#100, #103 and #104. It supersedes the
Fargate, API Gateway and Cognito runtime in the [ADR](AWS_ARCHITECTURE.md) once
approved. The ADR's data, audio, secrets, backup and logging rules still apply.

## Architecture

```mermaid
flowchart LR
  U[Owner's browser] -->|HTTPS| CF[Cloudflare DNS + Access login]
  CF <-->|outbound tunnel| T
  subgraph AWS us-east-1
    subgraph EC2[EC2 t4g.small, no inbound rules]
      T[cloudflared] --> C[Caddy route allowlist] --> A[FastAPI + /ui/]
    end
    A -->|TLS verify-full| R[(RDS PostgreSQL 16, private)]
    ECR[ECR] --> EC2
    SM[Secrets Manager] --> EC2
    EC2 --> CW[CloudWatch] --> SNS[SNS email]
    B[AWS Budgets] --> SNS
  end
  O[Owner's terminal] -->|Session Manager| EC2
```

## Specification

| Area | Choice |
| --- | --- |
| Region, hostname | `us-east-1`, `techcards.brezal.mx` (DNS stays at Cloudflare) |
| Compute | One EC2 `t4g.small` (2 vCPU Arm, 2 GiB), Amazon Linux 2023, 16 GiB encrypted gp3, standard CPU credits |
| Containers | API, Caddy 2.11.9 and cloudflared 2026.12.2 under Docker Compose 5.8.1. Third-party images are pinned by digest |
| Database | RDS PostgreSQL 16 `db.t4g.micro`, Single-AZ, 20 GiB gp3, 14-day point-in-time recovery, deletion protection |
| Public access | Cloudflare Tunnel plus an Access policy listing the owner's email |
| Admin access | SSM Session Manager. No SSH, key pair or open port |
| Images | Private ECR, immutable tags, scan on push, last ten kept |
| Secrets | Secrets Manager. Terraform creates empty secrets and never sees values |
| Database roles | `techcards_app` (DML only) and `techcards_migrator` (schema owner) |
| Deployment | SSM document: pull a digest, migrate, roll out, check a real query |
| Alerts | Budget at 50/80/100% actual and 100% forecast; instance status, readiness, DB storage under 4 GiB, DB CPU over 80% |
| Logs | CloudWatch, 30 days. HTTP access logs are off because they record raw URLs |
| Infrastructure code | Terraform 1.10+, AWS provider 6.x, S3 state with locking |

### Why a tunnel instead of public Caddy with an IP allowlist

#103 proposed Caddy on ports 80/443 behind a source-IP allowlist. Let's Encrypt
cannot complete HTTP or TLS validation through that allowlist, and DNS
validation would put a DNS-editing token for all of `brezal.mx` on the
instance. An IP allowlist also breaks on mobile networks. The tunnel needs no
inbound port, and Access checks identity. The tradeoff is that Cloudflare
terminates TLS and can see the traffic, which is acceptable for synthetic data.

The app itself has no login. **Access is the only identity check** until #109.

### Published routes

Caddy answers 404 to everything else.

| Method | Path |
| --- | --- |
| GET | `/`, `/ui/*`, `/health`, `/decks`, `/decks/{id}/due`, `/cards`, `/templates`, `/analytics/learning`, `/study/next` |
| POST | `/study/{id}/reveal`, `/study/{id}/grade` |

This is wider than the ADR's four routes. The extra ones are read-only and feed
the Cabina dashboard. Creating and editing content, sources, errors,
interviews, audio, pronunciation and personal data are not published. Their
Cabina screens still appear and show an error until a UI change hides them.

### Monthly cost

On-demand `us-east-1` list prices from the AWS Price List on 2026-12-24, for 730
hours, before tax and credits.

| Item | Rate | USD |
| --- | --- | ---: |
| EC2 `t4g.small` | $0.0168/h | 12.26 |
| RDS `db.t4g.micro` | $0.016/h | 11.68 |
| RDS storage, 20 GiB gp3 | $0.115/GB | 2.30 |
| EC2 disk, 16 GiB gp3 | $0.08/GB | 1.28 |
| Public IPv4 | $0.005/h | 3.65 |
| Four secrets | $0.40 each | 1.60 |
| **Fixed subtotal** | | **32.77** |
| ECR, logs, state bucket and key, backups beyond the free allowance | estimate | 1-3 |

The account is shared with another project. Promotional credits cover both, so
they run out sooner than this table suggests. The budget counts only resources
tagged `Project=techcards-srs` and ignores credits, so it alerts on real usage.
Budgets sends delayed alerts and **does not stop spending**.

## Tools

On the owner's computer: AWS CLI v2 with the Session Manager plugin, Terraform
1.10+, Docker with Buildx, and `psql` 16+. Accounts: AWS, Cloudflare (Zero Trust
Free plan) and GitHub.

## Runbook

Every step here is run by the owner. Commands start at the repository root.

### 1. Approve and sign in

Decide the AWS account, the budget and the alert inbox. Check the account plan,
credit balance and expiry in Billing. Enable MFA on the root
user, then use short-lived credentials (`aws login` or IAM Identity Center).

```sh
export AWS_REGION=us-east-1
aws sts get-caller-identity
```

### 2. Create the Terraform state bucket (once)

```sh
ACCOUNT=$(aws sts get-caller-identity --query Account --output text)
BUCKET="techcards-tfstate-$ACCOUNT"
KEY=$(aws kms create-key --description "TechCards Terraform state" --query KeyMetadata.Arn --output text)
aws kms enable-key-rotation --key-id "$KEY"
aws s3api create-bucket --bucket "$BUCKET"
aws s3api put-public-access-block --bucket "$BUCKET" --public-access-block-configuration \
  BlockPublicAcls=true,IgnorePublicAcls=true,BlockPublicPolicy=true,RestrictPublicBuckets=true
aws s3api put-bucket-versioning --bucket "$BUCKET" --versioning-configuration Status=Enabled
aws s3api put-bucket-encryption --bucket "$BUCKET" --server-side-encryption-configuration \
  "{\"Rules\":[{\"ApplyServerSideEncryptionByDefault\":{\"SSEAlgorithm\":\"aws:kms\",\"KMSMasterKeyID\":\"$KEY\"},\"BucketKeyEnabled\":true}]}"
aws s3api put-bucket-policy --bucket "$BUCKET" --policy "{\"Version\":\"2012-10-17\",\"Statement\":[{\"Effect\":\"Deny\",\"Principal\":\"*\",\"Action\":\"s3:*\",\"Resource\":[\"arn:aws:s3:::$BUCKET\",\"arn:aws:s3:::$BUCKET/*\"],\"Condition\":{\"Bool\":{\"aws:SecureTransport\":\"false\"}}}]}"

cat > infra/aws/pilot.tfbackend <<END
bucket              = "$BUCKET"
key                 = "techcards-pilot/terraform.tfstate"
region              = "us-east-1"
kms_key_id          = "$KEY"
allowed_account_ids = ["$ACCOUNT"]
END
```

### 3. Provision

```sh
cd infra/aws
cp pilot.tfvars.example pilot.tfvars   # then edit every value
terraform init -backend-config=pilot.tfbackend
terraform plan -var-file=pilot.tfvars -out=pilot.tfplan
terraform apply pilot.tfplan           # billing starts here
```

Confirm the SNS email. The readiness alarm fires until the first deployment.

The budget reports zero until the `Project` tag is active. A new tag can take a
day to appear in Billing, then activate it:

```sh
aws ce update-cost-allocation-tags-status \
  --cost-allocation-tags-status TagKey=Project,Status=Active
```

```sh
INSTANCE=$(terraform output -raw instance_id)
DB_HOST=$(terraform output -raw database_endpoint)
REPO=$(terraform output -raw ecr_repository_url)
DOCUMENT=$(terraform output -raw deploy_document)
MASTER=$(terraform output -raw database_master_secret_arn)
cd ../..
```

### 4. Create the database roles

Leave this tunnel open in a second terminal (set `INSTANCE` and `DB_HOST` there):

```sh
aws ssm start-session --target "$INSTANCE" \
  --document-name AWS-StartPortForwardingSessionToRemoteHost \
  --parameters "host=$DB_HOST,portNumber=5432,localPortNumber=15432"
```

`hostaddr` uses the tunnel while `host` keeps certificate verification intact.

```sh
curl -fsSo /tmp/rds-ca.pem https://truststore.pki.rds.amazonaws.com/global/global-bundle.pem
export PGPASSWORD=$(aws secretsmanager get-secret-value --secret-id "$MASTER" \
  --query SecretString --output text | python3 -c 'import json,sys; print(json.load(sys.stdin)["password"])')
CONN="host=$DB_HOST hostaddr=127.0.0.1 port=15432 dbname=techcards user=techcards_admin sslmode=verify-full sslrootcert=/tmp/rds-ca.pem"
psql "$CONN" -f infra/aws/sql/roles.sql

APP_PW=$(openssl rand -hex 24); MIG_PW=$(openssl rand -hex 24)
printf "ALTER ROLE techcards_app PASSWORD '%s';\nALTER ROLE techcards_migrator PASSWORD '%s';\n" \
  "$APP_PW" "$MIG_PW" | psql "$CONN" -q
```

### 5. Store the database URLs

```sh
TLS='sslmode=verify-full&sslrootcert=/etc/ssl/rds/ca.pem'
printf 'postgresql+psycopg://techcards_app:%s@%s:5432/techcards?%s' "$APP_PW" "$DB_HOST" "$TLS" |
  aws secretsmanager put-secret-value --secret-id techcards-pilot/app_database_url --secret-string file:///dev/stdin
printf 'postgresql+psycopg://techcards_migrator:%s@%s:5432/techcards?%s' "$MIG_PW" "$DB_HOST" "$TLS" |
  aws secretsmanager put-secret-value --secret-id techcards-pilot/migration_database_url --secret-string file:///dev/stdin
unset APP_PW MIG_PW PGPASSWORD
```

### 6. Configure Cloudflare

Create the Access application **before** the hostname, so the app is never
reachable without a login.

1. Zero Trust > Access > Applications: add a self-hosted application for
   `techcards.brezal.mx`. Allow only the owner's email. Use a one-time PIN or
   Google as the login method, and set the cookie to `SameSite=Lax`, `HttpOnly`.
2. Networks > Tunnels: create a cloudflared tunnel named `techcards-pilot` and
   copy its token.
3. Add the public hostname `techcards.brezal.mx` with service
   `http://caddy:8080`. Under its Access settings, enable **Protect with
   Access** so the connector also validates the login token. Cloudflare creates
   the DNS record.

```sh
read -rs TOKEN && printf %s "$TOKEN" |
  aws secretsmanager put-secret-value --secret-id techcards-pilot/tunnel_token --secret-string file:///dev/stdin
unset TOKEN
```

### 7. Build, push and deploy

The instance is Arm, so an x86 computer needs QEMU emulation once:
`docker run --privileged --rm tonistiigi/binfmt --install arm64`.

```sh
aws ecr get-login-password | docker login --username AWS --password-stdin "${REPO%%/*}"
TAG=$(git rev-parse --short HEAD)
docker buildx build --platform linux/arm64 --provenance=false --target runtime -t "$REPO:$TAG" --push .
DIGEST=$(aws ecr describe-images --repository-name techcards-pilot --image-ids imageTag="$TAG" \
  --query 'imageDetails[0].imageDigest' --output text)

COMMAND=$(aws ssm send-command --document-name "$DOCUMENT" --instance-ids "$INSTANCE" \
  --parameters "ImageDigest=$DIGEST" --query Command.CommandId --output text)
aws ssm wait command-executed --command-id "$COMMAND" --instance-id "$INSTANCE"
aws ssm get-command-invocation --command-id "$COMMAND" --instance-id "$INSTANCE" \
  --query '[Status,StandardOutputContent,StandardErrorContent]' --output text
```

### 8. Load synthetic cards

The database starts empty and content creation is not published. Open the full
Cabina privately, then browse to `http://localhost:18000/ui/`:

```sh
aws ssm start-session --target "$INSTANCE" --document-name AWS-StartPortForwardingSession \
  --parameters 'portNumber=8000,localPortNumber=18000'
```

Use synthetic content only. Do not enter real interview answers or errors.

### 9. Release checks

- In a private window, `https://techcards.brezal.mx/ui/` asks for a login, and an
  email outside the policy is refused.
- `curl -sI https://techcards.brezal.mx/decks` redirects to the login.
- Signed in, `/docs` and `/errors` return 404 and one card can be graded.
- The instance has no inbound security group rules, and RDS is not public.
- The readiness alarm is OK, the SNS subscription is confirmed and the `Project`
  cost allocation tag is active.

If any check fails, delete the tunnel hostname. That closes public access at once.

## Rollback

Send the deploy document again with the previous digest, which each deployment
prints. If the failed release added migrations, also pass `Migrate=false`, and
only when the older code works with the newer schema. Otherwise restore RDS to a
new instance as the ADR describes.

A failed migration leaves the running version in place. A failed readiness check
does **not** roll back automatically, because the schema may already have moved.

## Teardown

Follow [Retention, teardown and costs](../infra/aws/README.md#retention-teardown-and-costs).
ECR must be emptied first. Then delete the tunnel and the Access application.

## Verified and pending

Verified offline: Terraform validation and mocked plan tests, plus the deploy
script on a disposable amd64 Docker host with a simulated AWS CLI and PostgreSQL
16 over `verify-full` TLS. That covered migration, role separation, blocked
routes, a failed migration, rollback, and readiness with the database down.

Pending: an arm64 build, a real `plan`, host setup on Amazon Linux 2023, the
CloudWatch log driver, and the Cloudflare tunnel and login. A restore drill is
required before relying on the recovery targets.
