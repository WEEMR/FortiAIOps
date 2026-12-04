# FortiAIOps Terraform deployment

Deploy FortiAIOps to AWS, Azure, or both from this folder. Each cloud has an independent `"yes"` / `"no"` switch. The project creates separate networks and a public IP for each enabled VM. It creates no DNS records or cross-cloud connection.

## AWS CloudFormation deployment

Open the [FortiAIOps guide](https://guides.fortinetpslab.com/fortiaiops) and copy the verified launcher command into AWS CloudShell. If you already extracted the verified project ZIP in CloudShell, run `bash AWS/FortiAIOps_CloudShell.sh` from the project root.

1. **Create** defaults to `us-east-1`. Enter your username, then paste your workstation or VPN public IPv4 using the guide’s **Copy /32** button. A bare public IPv4 also works. The launcher preserves the name you enter. For example, `Alex` creates stack `AlexFortiAIOps` with Name tag `Alex_FortiAIOps` and resources such as `Alex_FortiAIOps_VPC`, `Alex_FortiAIOps_NSG`, `Alex_FortiAIOps_VM` and `Alex_FortiAIOps_PIP`. Use a leading letter and up to 24 letters and numbers total. The launcher resolves the latest regional FortiAIOps BYOL image from the AWS Marketplace public SSM parameter and pins the displayed AMI to this creation. Your caller needs `ssm:GetParameter` and access to the [Fortinet Marketplace listing](https://aws.amazon.com/marketplace/pp/prodview-e3njrmsnnpyma). Enter the name of an existing regional EC2 key pair. Review the lab defaults and scoped IAM helper role, then type `CREATE`. Creation provisions a dedicated VPC, appliance, disks and Elastic IP.
2. **Verify** shows the named stack's status, management URL and EC2 health checks. Open the URL from your trusted network. For the FortiAIOps 3.x image, sign in as `admin` with the physical ID of **Appliance** from the stack's **Resources** tab, then change the password. Custom images may use different initial credentials.
3. **Destroy** displays the selected account, region and stack ARN. Save any data you need, then type `DELETE` followed by a space and that full ARN. CloudFormation terminates the appliance, deletes both disks and releases the Elastic IP. The launcher waits for completion.

For **Verify** and **Destroy**, enter the same username or press Enter to provide an existing stack name. Both actions recognize previously released templates and look up both the current name (for example, `AlexFortiAIOps`) and the older lowercase name (`FortiAIOps-alex`). If both exist, select the exact stack. Custom and untagged console stacks can be selected by exact name. For console deployment, select **Create stack → Upload a template file** and choose [AWS/FortiAIOps_CloudFormation.yaml](AWS/FortiAIOps_CloudFormation.yaml). Use `AlexFortiAIOps` for the stack name and `Alex` for `NamePrefix` when deploying as Alex. Leave the optional AMI override empty to use the current Marketplace image. The template selects the second available standard Availability Zone and permits TCP 22 and 443 from the management CIDR, UDP 514 and 4013 from IPv4 senders, and outbound IPv4. The default security group is emptied. Choose **I acknowledge that AWS CloudFormation might create IAM resources with custom names** to authorize the scoped stack helper.

The same case-preserving prefix applies to the subnet, network interface, internet gateway, route table, default network ACL, default security group, appliance security rules, both EBS volumes and helper resources. The IAM role includes the AWS region (for example, `Alex_FortiAIOps_HelperRole_us_east_1`). AWS assigns the underlying resource IDs.

CloudFormation owns this lab for its lifetime. Use stack change sets for updates. Changes requiring instance replacement can require a fresh stack because the primary ENI is exclusive to one instance. Terraform deployments have their own state and lifecycle.

## Before you start

- Install [Terraform](https://developer.hashicorp.com/terraform/install), version 1.6.2 or later within the 1.x series. Retain `.terraform.lock.hcl`; it pins AWS 6.18.0, AzAPI 2.13.0, and HTTP 3.5.0.
- Have permissions, quotas, and image access for each enabled cloud. Authenticate only the clouds you deploy, unless the state still contains resources in a cloud you are removing.
- Review the lab settings below and the applicable Marketplace terms. This package contains Terraform configuration, not a Fortinet image or license.

| Setting | AWS | Azure |
|---|---|---|
| Region | `us-east-1` | `eastus` |
| VM size | `t3.2xlarge` | `Standard_F8s_v2` |
| CPU / memory | 8 vCPUs / 32 GiB | 8 vCPUs / 16 GiB |
| OS disk | 17 GiB, gp3 | Marketplace image size, Standard SSD |
| Data disk | 100 GiB, gp3 | 100 GiB, Standard SSD |
| VPC / VNet and subnet | `10.250.17.0/24` | `10.250.17.0/24` |
| Private IP | `10.250.17.10` | `10.250.17.10` |
| Public IP | Elastic IP | Static Standard public IP |

These are lab defaults. Fortinet’s [3.6.0 hardware requirements](https://docs.fortinet.com/document/fortiaiops/3.6.0/user-guide/4548/pre-installation-requirements) list 8 CPUs, 32 GB RAM and 500 GB of data storage. Both lab data disks are 100 GiB, below that published minimum. The AWS starter selects the smallest Marketplace-listed instance meeting those compute requirements. T3 is burstable and sustained CPU usage can incur surplus credit charges. Preserve your existing Terraform input file during upgrades. Older inputs that omit `FAO_Disk_Type` keep gp2. Changing that setting on an existing inline data disk can replace the instance and delete its disks. Azure rejects data-disk input below 100 GiB in this configuration. Cloud charges and Fortinet licensing depend on your selected image, region, size, disks, public IPs, traffic, and subscription terms.

## 1. Edit your input file

Open the extracted `FortiAIOps_Terraform` folder containing `main.tf` and the included sanitized `User_Input.auto.tfvars`. Open `User_Input.auto.tfvars` in your editor and enter your settings. Terraform loads this file automatically; no copy command or `-var-file` option is needed.

Both cloud switches start at `"no"`, with no credentials or AMI selected. Change the switch for each cloud you want to deploy to `"yes"` and complete its required inputs below. AWS and Azure may both be enabled.

Keep your completed input file private. Use a new empty folder for a new download; do not overwrite an existing deployment’s input file or state. The unchanged `Shared_Resources/User_Input.auto.tfvars.example` remains available as a recovery template if you delete the starter.

```hcl
username                = "fortilab"
create_FortiAIOps        = "yes" # AWS
create_Azure_FortiAIOps  = "no"  # Azure; both may be "yes"
```

`username` supplies the resource naming prefix, for example `fortilab_TF_FortiAIOps_NSG`. It also supplies the Azure VM provisioning username. It is separate from the FortiAIOps appliance's `admin` account.

### AWS inputs

Use an authenticated AWS profile or the standard AWS environment credentials. Set `keyname` to an existing EC2 key-pair **name** in your selected region. Supply an accessible FortiAIOps AMI for that region; no AMI is selected by default.

```hcl
keyname = "YOUR_EXISTING_AWS_KEYPAIR"
FAO_VM_AMI = { us-east-1 = "ami-YOUR_FORTIAIOPS_IMAGE" }
```

Replace the illustrative AMI placeholder with a real AMI ID. Confirm your account's Marketplace entitlement and that the product supports the chosen region and instance type. Terraform uses the key-pair name; it does not upload your private key.

### Azure inputs

Use an Azure CLI session or a service principal. The input file supports `subscription_id`, `tenant_id`, `client_id`, and `client_secret`; the provider also supports the normal `ARM_*` authentication environment variables. For a service principal, use the Application (client) ID, the associated Directory (tenant) ID, and the client secret's **Value**, not its Secret ID.

Supply `password` in your local input file or through `TF_VAR_password`. Use 12–72 characters and satisfy Azure password complexity rules. This is the Azure VM provisioning password, not a guarantee of the appliance's GUI password.

The default Marketplace VM image is `fortinet:fortinet-fortiaiops:fortinet_fortiaiops-vm:3.4.1`. Read and accept its terms for your subscription before applying, using the Azure portal or [Microsoft's terms workflow](https://learn.microsoft.com/en-us/azure/virtual-machines/linux/cli-ps-findimage#accept-the-terms). Ensure `Microsoft.Compute` and `Microsoft.Network` are registered; this project does not register subscription-wide providers automatically.

## 2. Review access and deploy

SSH (TCP 22) and HTTPS (TCP 443) use the public IPv4 address of the computer running Terraform, restricted to `/32`. If you use a VPN, proxy, or remote runner, set `Management_Source_CIDR` explicitly to the public IPv4 CIDR used by your management connection. `0.0.0.0/0` is rejected for management access.

UDP 514 and UDP 4013 are open to `0.0.0.0/0` on both clouds. Outbound traffic is unrestricted. Review these application-traffic defaults for your environment.

```sh
terraform init
terraform validate
terraform plan
terraform apply
```

Review the plan before entering `yes`. Run these commands from the same project folder. Keep your local inputs, private keys, state, and saved plans private; state can contain passwords even when Terraform hides them in output.

## 3. Connect to FortiAIOps

After initialization completes, open the HTTPS URL under the AWS or Azure section of the `FortiAIOps` output. Only enabled clouds appear; the summary is omitted when both deployment switches are `"no"`. Allow the appliance to finish startup. Its initial certificate may not be trusted by your browser; verify that the address is your deployed public IP before continuing.

The connection summary is formatted text with dashed cloud headings. Normal `terraform apply` adds its standard `<<EOT` / `EOT` markers. To display just the text, run:

```sh
terraform output -raw FortiAIOps
```

- **AWS FortiAIOps 3.x:** username `admin`; the initial password is the EC2 instance ID shown as `Password` in the connection details. The separate sensitive compatibility output remains available with `terraform output -raw AWS_FortiAIOps_Initial_Password`. Custom images may differ. Change the appliance password when prompted.
- **Azure:** username `admin`; `Initial_Password` shows `blank` (leave the password field empty). Set a new password when prompted, using Serial Console if needed. Subsequent logins use the password set inside the appliance. Terraform does not track that changed password.

See Fortinet's [initial configuration](https://docs.fortinet.com/document/fortiaiops/3.4.0/user-guide/509334/initial-fortiaiops-configuration) and [AWS deployment](https://docs.fortinet.com/document/fortiaiops/3.4.0/user-guide/908492/amazon-web-services-aws) documentation for image-specific login and setup details.

Azure boot diagnostics is enabled using Azure-managed storage. Open the VM's Serial Console in the Azure portal; subscription-level Serial Console access, your Azure permissions, and the image's terminal configuration must also permit it. This project does not change subscription-wide access or assign roles.

## 4. Clean up

From the same folder with its original state and the necessary cloud credentials:

```sh
terraform plan -destroy
terraform destroy
```

Review the destruction plan and enter `yes` only for the resources you intend to remove. Destroy removes resources tracked in this state, including the configured VM disks and public IPs; save any data you need first.

Changing a cloud's deployment switch from `"yes"` to `"no"` also schedules that cloud's tracked resources for deletion on the next apply. It does not pause a deployment. When disabling an existing AWS deployment, set `AWS_Use_Credentials = "yes"` until deletion succeeds so Terraform can refresh and delete it. Once no AWS resources remain in state, reset this credential switch to `"no"` for Azure-only operation.

Keep the state file and a known working release for the lifetime of the deployment. Do not replace a deployed folder with a fresh empty state or copy new files over local inputs. Review update and destroy plans before applying configuration changes. If automatic public-IP lookup is unavailable during planning or cleanup, use the explicit `Management_Source_CIDR` override.

If Azure startup repeatedly reports `No secondary storage found`, check the attached managed disk and its actual capacity before troubleshooting the GUI. Increasing an input on an existing VM does not prove that Azure expanded its managed disk. See [Azure managed-disk expansion](https://learn.microsoft.com/en-us/azure/virtual-machines/linux/expand-disks); disks cannot be shrunk.
