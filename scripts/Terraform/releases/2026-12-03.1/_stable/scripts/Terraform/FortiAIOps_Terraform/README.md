# FortiAIOps Terraform deployment

Deploy FortiAIOps to AWS, Azure, or both from this folder. Each cloud has an independent `"yes"` / `"no"` switch. The project creates separate networks and a public IP for each enabled VM. It creates no DNS records or cross-cloud connection.

## AWS CloudFormation deployment

To deploy a separate AWS lab, extract the verified project ZIP. In the CloudFormation console, select the AWS region containing your FortiAIOps AMI and EC2 key pair. Choose **Create stack**, then **Upload a template file**, and select [AWS/FortiAIOps_CloudFormation.yaml](AWS/FortiAIOps_CloudFormation.yaml).

1. Enter a stack name, the regional FortiAIOps AMI ID, the existing key-pair name and your trusted management IPv4 CIDR. For a single workstation use its public IPv4 with `/32`. If using CloudShell, supply the address of the workstation or VPN from which you will open the appliance.
2. Review the lab defaults in the table below. The stack selects the second available standard Availability Zone. TCP 22 and 443 accept connections from the management CIDR, UDP 514 and 4013 accept IPv4 senders, and outbound IPv4 is unrestricted. The template uses `_CF_FortiAIOps_` in resource names.
3. Review the resources and acknowledge IAM role creation. A stack helper resolves the AMI root device and VPC main route table, clears the default security group's rules and labels the individual disks. The appliance uses the dedicated security group. Choose **Submit** when ready.
4. After **CREATE_COMPLETE**, open **Outputs → ApplianceURL**. For the FortiAIOps 3.x image, sign in as `admin` with the physical ID of **Appliance** from the **Resources** tab and change the password. Custom images can have different first-login credentials.
5. To retire this lab, save any required appliance data, then delete this stack in CloudFormation. Deleting the stack terminates the appliance, deletes both disks and releases its Elastic IP.

CloudFormation owns this lab for its lifetime. Use stack change sets for updates. Changes requiring instance replacement can require a fresh stack because the primary ENI is exclusive to one instance. Terraform deployments have their own state and lifecycle.

## Before you start

- Install [Terraform](https://developer.hashicorp.com/terraform/install), version 1.6.2 or later within the 1.x series. Retain `.terraform.lock.hcl`; it pins AWS 6.18.0, AzAPI 2.13.0, and HTTP 3.5.0.
- Have permissions, quotas, and image access for each enabled cloud. Authenticate only the clouds you deploy, unless the state still contains resources in a cloud you are removing.
- Review the lab settings below and the applicable Marketplace terms. This package contains Terraform configuration, not a Fortinet image or license.

| Setting | AWS | Azure |
|---|---|---|
| Region | `us-east-1` | `eastus` |
| VM size | `c6a.2xlarge` | `Standard_F8s_v2` |
| CPU / memory | 8 vCPUs / 16 GiB | 8 vCPUs / 16 GiB |
| OS disk | 17 GiB, gp2 | Marketplace image size, Standard SSD |
| Data disk | 100 GiB, gp2 | 100 GiB, Standard SSD |
| VPC / VNet and subnet | `10.250.17.0/24` | `10.250.17.0/24` |
| Private IP | `10.250.17.10` | `10.250.17.10` |
| Public IP | Elastic IP | Static Standard public IP |

These are lab defaults. Fortinet's [3.4.0 sizing requirements](https://docs.fortinet.com/document/fortiaiops/3.4.0/user-guide/4548/pre-installation-requirements) specify 8 CPUs, 32 GB RAM, and 500 GB data storage. The smaller lab configuration does not establish vendor support. Azure rejects data-disk input below 100 GiB in this configuration. Cloud charges and Fortinet licensing depend on your selected image, region, size, disks, public IPs, traffic, and subscription terms.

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
