# aws-platform-reference

A reference AWS platform built with Terraform: a three-AZ VPC, a hardened Amazon EKS cluster, and cost guardrails (budget alerts plus an off-hours EC2 scheduler). Each component has its own Terraform state and a CI pipeline that validates every change.

This is a personal reference implementation. It shows how I approach this kind of work; it is not code from any employer or client.

<img width="2000" height="1080" alt="image" src="https://github.com/user-attachments/assets/8452010e-e125-47c1-9426-2297d19d4ce0" />


## What's in it

| Path | What it does |
|---|---|
| [`terraform/modules/vpc`](terraform/modules/vpc) | VPC across 3 AZs with public and private subnets, NAT, an S3 gateway endpoint, REJECT flow logs, and a deny-all default security group. |
| [`terraform/modules/eks`](terraform/modules/eks) | EKS with a private API endpoint, KMS-encrypted secrets, control plane logs, IRSA, and a managed node group. |
| [`terraform/modules/cost_guardrails`](terraform/modules/cost_guardrails) | Monthly AWS Budget with SNS email alerts, plus a Lambda that stops tagged EC2 instances outside working hours. |
| [`terraform/live/dev`](terraform/live/dev) | The dev environment, split into `network`, `eks`, and `cost` stacks with separate state files. |
| [`lambda/offhours_scheduler`](lambda/offhours_scheduler) | Python 3.12 handler and unit tests. |
| [`.gitlab-ci.yml`](.gitlab-ci.yml) | Validate, plan on merge requests, and apply manually per component, using GitLab OIDC instead of stored AWS keys. |
| [`.github/workflows/ci.yml`](.github/workflows/ci.yml) | `terraform fmt`, `terraform validate` for every stack, and the Lambda unit tests. |

## Design decisions

**Separate state per component.** `network`, `eks`, and `cost` each have their own state file. A mistake in the EKS stack can't plan a change to the VPC, and each plan stays small enough to review. The EKS stack reads subnet IDs from the network stack's outputs through `terraform_remote_state`.

**Least privilege at every layer.**
- The VPC CNI runs under its own IRSA role, so worker nodes don't carry `AmazonEKS_CNI_Policy` on their instance role.
- Nodes are reached through SSM Session Manager; there are no SSH keys.
- The scheduler Lambda may start or stop an instance only if it carries `Schedule=office-hours`. The IAM policy enforces this with a tag condition, so a bug in the code can't stop production servers.
- CI assumes an AWS role through OIDC, so there are no long-lived access keys to leak.

**Private by default.** The Kubernetes API endpoint is private unless you enable public access and list allowed CIDRs. `0.0.0.0/0` is rejected by variable validation. The default security group has no rules.

**Cost controls built in.**
- One NAT gateway in dev instead of one per AZ. Set `single_nat_gateway = false` for production.
- An S3 gateway endpoint keeps S3 traffic from private subnets off the NAT gateway, which charges per GB processed.
- Spot capacity for the dev node group.
- Budget alerts at 80% of actual spend and 100% of forecast spend.
- The off-hours scheduler stops opted-in non-production instances from 19:00 to 09:00 IST on weekdays.

**Auditable.** EKS API, audit, and authenticator logs go to CloudWatch with a set retention. VPC flow logs capture rejected traffic. Every resource is tagged with environment, component, and `ManagedBy = terraform`.

## Deploy it

Running this creates billable resources, including the EKS control plane, a NAT gateway, and EC2 nodes. Destroy them when you're done.

Prerequisites: Terraform 1.10 or later, AWS credentials, and an S3 bucket for state with versioning enabled.

```bash
cd terraform/live/dev
cp backend.hcl.example backend.hcl        # set your state bucket
cp cost/terraform.tfvars.example cost/terraform.tfvars

# Order matters: eks reads outputs from network.
for stack in network eks cost; do
  (cd "$stack" && terraform init -backend-config=../backend.hcl && terraform apply)
done
```

The `eks` stack needs the state bucket name as an input:

```bash
cd eks && terraform apply -var="state_bucket=<your-bucket>"
```

After applying `cost`, confirm the SNS subscription email. Then tag any non-production instance with `Schedule=office-hours` to include it in the scheduler.

To tear down, destroy in reverse order: `cost`, `eks`, then `network`.

## Run the checks locally

```bash
terraform fmt -check -recursive terraform
for stack in network eks cost; do
  (cd terraform/live/dev/$stack && terraform init -backend=false && terraform validate)
done

cd lambda/offhours_scheduler && python -m unittest discover -s tests -v
```
