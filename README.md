# AWS Mumbai Self-Healing Personal VPN (Tailscale Exit Node)

A fully automated, self-healing personal Indian VPN server deployed on **AWS EC2 (Mumbai / `ap-south-1`)** using **Terraform**, **GitHub Actions**, and **Tailscale Exit Nodes**.

If the EC2 instance is ever stopped, deleted, or terminated, GitHub Actions detects the drift on its daily schedule (or when triggered manually), rebuilds the Ubuntu server automatically, and Tailscale auto-approves it as an Exit Node with zero manual intervention.

---

## Architecture Overview

- **Cloud Provider:** AWS (Region: `ap-south-1` / Mumbai)
- **Compute & Networking (managed by Terraform):**
  - Custom VPC (`10.0.0.0/16`) & Public Subnet (`10.0.1.0/24`)
  - Internet Gateway & Route Table
  - Security Group allowing **only inbound UDP port `41641`** (Tailscale direct peer-to-peer traffic) — **no public SSH port `22` exposed**
  - Ubuntu 24.04 LTS EC2 instance (`t3.micro` with 8 GB `gp3` volume)
- **VPN Layer:** Tailscale acting as an Exit Node (`--advertise-exit-node`, `--advertise-tags=tag:vpn-exit`, `--ssh`)
- **State Management:** Amazon S3 remote backend with **S3 native state locking** (`use_lockfile = true`, Terraform 1.10+ — no DynamoDB table required)
- **Authentication:** Least-privilege IAM user (`terraform-runner`) stored in GitHub Repository Secrets
- **Automation:** GitHub Actions (`.github/workflows/deploy.yaml`) running on push, pull requests, manual dispatch, and a daily cron schedule (`0 3 * * *` UTC)

---

## Repository Structure

```text
aws-india-vpn/
├── .github/
│   └── workflows/
│       └── deploy.yaml         # CI/CD & daily self-healing workflow
├── terraform/
│   ├── backend.tf              # S3 remote state + native locking
│   ├── provider.tf             # AWS provider & Terraform >= 1.10.0
│   ├── variables.tf            # Region, instance type, Tailscale auth key
│   ├── main.tf                 # VPC, Subnet, IGW, RT, SG, EC2 instance
│   ├── outputs.tf              # Outputs vpn_public_ip and vpn_instance_id
│   └── startup.sh.tftpl        # Cloud-init script (IP forwarding + Tailscale)
├── .gitignore
└── README.md
```

---

## Prerequisites

- An **AWS account** (Free Plan / Free Tier eligible)
- A **GitHub account** and repository
- A **Tailscale account** (free Personal plan)

---

## Step 1: AWS Setup (One-Time Manual Bootstrap)

Because Terraform needs an S3 bucket to store its state file *before* it can run `terraform init`, the state bucket and IAM runner are created once manually.

### 1.1 Create the S3 State Bucket in Mumbai (`ap-south-1`)
1. Open the **AWS Console** and switch the region to **Asia Pacific (Mumbai) `ap-south-1`**.
2. Go to **S3** > **Create bucket**.
3. **Bucket name:** Choose a globally unique name (e.g., `my-india-vpn-tfstate-2026-name`).
4. **Block Public Access:** Keep **Block all public access** checked.
5. **Bucket Versioning:** Select **Enable** (protects state history).
6. **Default encryption:** Leave **SSE-S3** enabled.
7. Click **Create bucket**.

### 1.2 Create a Least-Privilege S3 Policy
1. Go to **IAM** > **Policies** > **Create policy**.
2. Switch to the **JSON** editor, paste the policy below, and replace `YOUR-BUCKET-NAME`:

```json
{
  "Version": "2012-10-17",
  "Statement": [
    {
      "Sid": "TerraformStateBucketList",
      "Effect": "Allow",
      "Action": "s3:ListBucket",
      "Resource": "arn:aws:s3:::YOUR-BUCKET-NAME"
    },
    {
      "Sid": "TerraformStateObjectReadWrite",
      "Effect": "Allow",
      "Action": [
        "s3:GetObject",
        "s3:PutObject",
        "s3:DeleteObject"
      ],
      "Resource": "arn:aws:s3:::YOUR-BUCKET-NAME/*"
    }
  ]
}
```
*(Note: `s3:DeleteObject` is required so Terraform can remove the `.tflock` lock file after each run.)*

3. Name the policy **`TerraformStateBucketPolicy`** and click **Create policy**.

### 1.3 Create the `terraform-runner` IAM User (Programmatic Only)
1. Go to **IAM** > **IAM users** > **Create user**.
2. **User name:** `terraform-runner` (no console password required).
3. Attach these **two** policies directly:
   - `TerraformStateBucketPolicy` (custom policy created above)
   - `AmazonEC2FullAccess` (AWS managed policy covering EC2, VPC, Subnets, Route Tables, Internet Gateways, and Security Groups)
4. Open `terraform-runner` > **Security credentials** > **Create access key** > **Command Line Interface (CLI)**.
5. Copy and securely store the **Access Key ID** and **Secret Access Key**.

> **Note on AWS Free Plan & OIDC:** Under AWS's simplified Free Plan experience, creating IAM Identity Providers (for GitHub OIDC) requires upgrading to advanced features (which permanently removes the account spend limit). Using a least-privilege IAM user with GitHub Secrets keeps Free Plan spend protections intact.

---

## Step 2: Tailscale Setup (ACL Auto-Approval)

Using a tag (`tag:vpn-exit`) with `autoApprovers` ensures any newly rebuilt server is immediately approved as an Exit Node without manual clicks—and tagged nodes do not require manual key-expiry disabling.

### 2.1 Configure Access Controls (ACLs)
1. Open the [Tailscale Admin Console](https://login.tailscale.com/admin/acls/file) > **Access controls** > **JSON editor**.
2. Add `tagOwners` and `autoApprovers` (keep your existing `acls` or `grants` rules intact, and replace `YOUR_EMAIL@example.com`):

```json
{
  "tagOwners": {
    "tag:vpn-exit": ["YOUR_EMAIL@example.com"]
  },
  "autoApprovers": {
    "exitNode": ["tag:vpn-exit"]
  }
}
```
3. Click **Save**.

### 2.2 Generate a Tagged Reusable Auth Key
1. Go to **Settings** > **Keys** > **Generate auth key**.
2. Enable **Reusable**.
3. Enable **Tags** and select **`tag:vpn-exit`**.
4. Click **Generate key** and copy the `tskey-auth-...` string.

---

## Step 3: GitHub Repository Secrets

In your GitHub repository, go to **Settings** > **Secrets and variables** > **Actions** > **New repository secret** and add:

| Secret Name | Value |
| :--- | :--- |
| `AWS_ACCESS_KEY_ID` | `terraform-runner` Access Key ID (`AKIA...`) |
| `AWS_SECRET_ACCESS_KEY` | `terraform-runner` Secret Access Key |
| `TAILSCALE_AUTH_KEY` | Reusable Tailscale Auth Key tagged with `tag:vpn-exit` |

> **Important:** Make sure there are **no leading/trailing spaces, quotes, or newlines** when pasting the AWS Secret Access Key (which would cause a `403 SignatureDoesNotMatch` error).

---

## Step 4: Terraform & Workflow Configuration

1. Update `bucket` in `terraform/backend.tf` with your exact S3 state bucket name.
2. Confirm `terraform/startup.sh.tftpl` includes `--advertise-tags=tag:vpn-exit`:

```bash
#!/bin/bash
set -euxo pipefail

echo 'net.ipv4.ip_forward = 1' | tee -a /etc/sysctl.d/99-tailscale.conf
echo 'net.ipv6.conf.all.forwarding = 1' | tee -a /etc/sysctl.d/99-tailscale.conf
sysctl -p /etc/sysctl.d/99-tailscale.conf

curl -fsSL https://tailscale.com/install.sh | sh

tailscale up \
  --authkey="${tailscale_auth_key}" \
  --advertise-exit-node \
  --advertise-tags=tag:vpn-exit \
  --hostname="aws-india-exit-node" \
  --ssh
```

3. Confirm `.gitignore` excludes local state and any downloaded AWS credential CSV:

```text
**/.terraform/*
*.tfstate
*.tfstate.*
*.tfvars
.terraform.lock.hcl
terraform-runner_accessKeys.csv
```

---

## Step 5: Deploy via GitHub Actions

1. Push your files to the `main` branch.
2. Open the **Actions** tab > **Deploy & Self-Heal AWS Mumbai VPN**.
3. If triggering manually, click **Run workflow** > select **`main`** > **Run workflow**.
4. Once **Terraform Apply** finishes (1–2 minutes), expand the log output to view:
   - `vpn_public_ip` (your Indian EC2 public IP)
   - `vpn_instance_id`
5. Wait ~60–90 seconds for cloud-init to finish, then confirm `aws-india-exit-node` appears in [Tailscale Machines](https://login.tailscale.com/admin/machines) with both **`tag:vpn-exit`** and an approved **Exit Node** badge.

---

## Step 6: Connecting Devices

### Phone / Laptop
1. Open the **Tailscale** app and sign in.
2. Select **`aws-india-exit-node`** under **Exit Node** and turn Tailscale **On**.
3. Visit `ifconfig.me` to confirm your IP matches `vpn_public_ip`.

### Amazon Fire TV (Fire OS 7+)
Tailscale is not in the Amazon Appstore, so install it via sideloading:
1. Go to **Settings** > **My Fire TV** > **About**, click your device name **7 times** to unlock **Developer options**.
2. Install **Downloader** from the Amazon Appstore, then enable **Install unknown apps** for **Downloader** under **Developer options**.
3. In **Downloader**, navigate to `pkgs.tailscale.com` > **Stable** > **Android**, download and install the **Universal Android APK**.
4. Open **Tailscale**, accept the VPN prompt, choose **Log in**, and scan the **QR code** with your phone.
5. Select **`aws-india-exit-node`** as the **Exit Node** and toggle Tailscale **On**.
   *(Tip: Disable key expiry for your Fire TV in the Tailscale Admin Console so it doesn't log out every 180 days. To update the APK later, uninstall and repeat step 3.)*

---

## Testing Self-Healing

1. In the AWS Console (**EC2** > **Instances**, Mumbai), note the current **Instance ID** and **Public IP**.
2. Terminate `aws-india-exit-node`.
3. In GitHub > **Actions** > **Deploy & Self-Heal AWS Mumbai VPN**, click **Run workflow**.
4. Terraform detects the missing instance (`1 to add, 0 to change, 0 to destroy`), launches a new Ubuntu server in Mumbai, registers it with Tailscale, and `autoApprovers` approves it automatically.
5. Delete the old offline entry from the Tailscale Machines page if desired.

---

## Security Best Practices Checklist

- [x] Root account MFA enabled & Zero Spend Budget alert active
- [x] Dedicated least-privilege IAM user (`terraform-runner`) instead of `AdministratorAccess`
- [x] S3 state bucket private, encrypted (SSE-S3), versioned, with native state locking
- [x] No public SSH port `22` open (only Tailscale UDP `41641` inbound)
- [x] Local `terraform-runner_accessKeys.csv` deleted from PC and excluded in `.gitignore`