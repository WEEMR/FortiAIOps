# FortiAIOps Terraform deployment

Deploy FortiAIOps to AWS, Azure, or both from this folder. Each cloud has an independent `"yes"` / `"no"` switch. The project creates separate networks and a public IP for each enabled VM. It creates no DNS records or cross-cloud connection.

## AWS CloudFormation deployment

Open the [FortiAIOps guide](https://guides.fortinetpslab.com/fortiaiops) and copy the verified launcher command into AWS CloudShell. If you already extracted the verified project ZIP in CloudShell, run `bash AWS/FortiAIOps_CloudShell.sh` from the project root.

1. **Create.** The launcher shows the region (default `us-east-1`), username and public IPv4 from the guide. Press **Enter** to accept them together or **2** to edit. If a value is missing, enter it when prompted. Review the stack, latest FortiAIOps Marketplace AMI and estimated N. Virginia cost. Press **Enter** or **1** to create, **2** to cancel, or **3** to edit the management IPv4, VPC, subnet and private IP. **4 · Deployment details** shows access rules, disk cleanup, the SSH key and setup Lambda/role. Choose **Data disk size** for 100 or 500 GiB gp3. Changes return to review with an updated estimate. In CloudShell, use a number or arrow keys to select an option, then press **Enter**. Wide terminals show the stack and network side by side. The CloudFormation bar counts completed resources and shows elapsed time. Press **D** to show the resource board. Press **D** again to return to the status strip. If your AWS identity lacks `cloudformation:ListStackResources`, it shows elapsed time while waiting for the stack. After stack creation, allow about 15 minutes for the appliance to boot. **Get your FortiAIOps license ready.** Apply it once the web console is available. Press **Enter** to skip the estimated boot timer.
2. **Verify.** Select **Verify in AWS** in the guide and paste the command in CloudShell to check your lab in N. Virginia. For another region, select **2** in the launcher menu. Verify reads EC2 status every 15 seconds while checks are pending, for up to ten minutes. It reports the result when the instance is running and both checks pass. Press **Ctrl-C** to stop waiting. Open **Console URL** from your permitted network. For FortiAIOps 3.x, sign in as `admin` with the value shown under **Password** (your EC2 instance ID). Change it at first login. Verify and Destroy match usernames case-insensitively in the selected AWS account and region. If several stacks match, select the exact name from the list. Without `cloudformation:ListStacks`, use the original capitalization.
3. **Destroy.** Review the stack, account and region. Press **Enter** or **1** to delete the displayed stack, or **2** to cancel. Stack deletion removes the appliance, both disks, the Elastic IP and any SSH key pair the stack created. Existing keys supplied to earlier releases remain yours. The guide’s **Destroy in AWS** button copies a command with your username and region. Paste it in CloudShell to open the delete review directly. After confirmation, the bar tracks deletion against the resources present at the start in a compact strip. Press **D** to show the resource board or return to the status strip. A missing progress permission leaves the stack waiter active.

Verify and Destroy also accept an existing stack name. With a prefilled username, enter `/stack` at the username prompt to select an existing stack by name. Without a prefilled username, press Enter at that prompt. If both the current and older stack names exist for a username, choose the one to use from the numbered list.

**Console deployment.** Upload [AWS/FortiAIOps_CloudFormation.yaml](AWS/FortiAIOps_CloudFormation.yaml). For Joe Doe, enter `JDoeFortiAIOps` as the stack name and `JDoe` for `NamePrefix`. Leave the AMI override empty for the latest Marketplace image. The launch role needs access to the [Fortinet listing](https://aws.amazon.com/marketplace/pp/prodview-e3njrmsnnpyma), the public AMI parameter, and permissions to manage EC2 key pairs and their Parameter Store entries. Acknowledge the named IAM role.

**SSH key.** The stack’s `KeyParameter` output gives the Parameter Store path for its private key. AWS deletes that parameter with the stack-owned key pair. [AWS key pair documentation](https://docs.aws.amazon.com/AWSCloudFormation/latest/TemplateReference/aws-resource-ec2-keypair.html)

The same case-preserving prefix applies to the subnet, network interface, internet gateway, route table, default network ACL, default security group, appliance security rules, both EBS volumes and helper resources. The IAM role includes the AWS region (for example, `JDoe_FortiAIOps_HelperRole_us_east_1`). AWS assigns the underlying resource IDs.

CloudFormation owns this lab for its lifetime. Use stack change sets for updates. Changes requiring instance replacement can require a fresh stack because the primary ENI is exclusive to one instance. Terraform deployments have their own state and lifecycle.

## Azure Cloud Shell (Bicep)

Select your target subscription in Azure Cloud Shell. Use the guide’s verified command at a Bash or PowerShell prompt, or run `bash Azure/FortiAIOps_CloudShell.sh` from the verified ZIP. The launcher accepts `--username NAME` and `--public-ip IPV4/32` as editable defaults. With no guide values, enter your username and the public IPv4 of your workstation or VPN.

1. **Create.** Enter the VM password in **Create settings**. It is visible as you type. With a guide username and public IPv4, press Enter once at **Use these settings** to accept the displayed region (default `eastus`), username and /32 together. Choose **2** to edit them. If a guide value is missing, enter the settings individually. The launcher resolves the Fortinet plan’s latest regional image and pins the displayed numeric version for this creation. Review the subscription, group, VM, network and cost. Use the arrow keys or a number, then press **Enter**. Choose **1 · Create**, **2 · Cancel**, **3 · Network settings** or **4 · Deployment details**. Details shows storage, management access and cleanup. Choose **Data disk size** for 100 GiB (default) or 500 GiB. The review updates the East US estimate before you confirm. Wide terminals show the lab and network side by side. The deployment bar counts down a three-minute estimate and shows Azure’s reported stack state. It reaches 100% when Azure confirms success. A separate 15-minute timer estimates appliance startup. Press Enter to skip it and use Verify for the console URL.
2. **Verify.** Select **Verify in Azure** in the guide and paste the command in Cloud Shell. It finds your lab in the active subscription. Choose a stack if several match. Check the stack status, VM provisioning and power state, actual image version, addresses and VM ID. Open the console URL from your permitted address. The reviewed Azure first-login instructions specify `admin` with an initially empty password. Set an appliance password at first login and consult the image’s FortiAIOps guide if the sign-in screen differs. Azure uses your case-preserving provisioning username and the password entered during Create.
3. **Destroy.** Review the subscription, stack and resource group. Press **Enter** or **1** to delete, or **2** to cancel. Keep other deployments out of this dedicated group until Destroy finishes. Azure first deletes the stack-managed resources, including the VM and its attached lab disks. The launcher verifies the group’s ownership and checks its inventory before deleting the empty group. If other resources remain it lists them and keeps the group. If an earlier Destroy left an empty, tagged lab group, run Destroy again to review it.

During Create or Destroy, the status strip shows the selected lab and elapsed time. Press **D** to show the resource board. It lists counts for the network, appliance and public IP, along with the resource group’s status. Press **D** again to return to the strip. Destroy progress counts completed steps through the final cleanup check.

The lab group for `JDoe` is `JDoe_FortiAIOps_RG`. Verify and Destroy also recognize the earlier `JDoe_Bicep_FortiAIOps_RG` name. If both groups have stacks, select the exact group at the prompt. Its subscription-level deployment stack has a unique suffix. Each launcher action checks scope and ownership. New lab stacks use normal Azure role-based access. Previously protected stacks keep their original deny settings. The operator needs permission to deploy at subscription scope, create the resource group and lab resources, and manage deployment stacks. Register `Microsoft.Compute` and `Microsoft.Network` and accept the Fortinet VM Marketplace terms in advance. Confirm regional VM availability, quota and licensing. [Microsoft deployment stack permissions](https://learn.microsoft.com/en-us/azure/azure-resource-manager/bicep/deployment-stacks)

The guide’s **Destroy in Azure** button opens the existing deletion review for the supplied username in the active subscription. Lookup ignores username case and displays the stored lab name and region. If more than one lab matches, choose the intended stack before reviewing Delete or Cancel. From a verified ZIP, the same entry point is `bash Azure/FortiAIOps_CloudShell.sh --username JDoe destroy-review`.

If Create stops before a stack appears, check the subscription Activity Log for its validation operation. If Azure reports `DeploymentStackTenantRegistrationFailed` with normal permissions, give Azure support the Activity Log correlation ID.

The VM uses `Standard_F8s_v2`, image-sized Standard SSD OS storage, a 100 GiB Standard SSD data disk and managed boot diagnostics. The East US estimate uses Linux PAYG at $0.338/hour, one Standard public IPv4 at $0.005/hour and $10.80/month in Standard SSD storage, assuming the previously observed 16 GiB OS disk and a 730-hour month. This gives approximately **$0.36/hour or $8.59/day**. Actual cost depends on region, image disk size, usage, transactions, licensing and subscription pricing. [Microsoft retail pricing](https://learn.microsoft.com/en-us/rest/api/cost-management/retail-prices/azure-retail-prices)

The subscription template `Azure/FortiAIOps.bicep` references `Azure/FortiAIOps.resources.bicep`. The compiled `Azure/FortiAIOps.json` includes both and deploys without a Bicep compiler. Its default image version is `latest`. The guide provides two deployment buttons. **Deploy to Azure - CloudShell** copies the personalized command and opens Azure Cloud Shell. Paste it at a PowerShell or Bash prompt and review the lab before creating it.

**Deploy to Azure - ARM Template** opens Microsoft's deployment form for `Azure/FortiAIOps.portal.json`, compiled from `Azure/FortiAIOps.portal.bicep`. Select your subscription and region, review the prefilled username and management IPv4, and paste or type the VM password once in Azure’s secure field. Azure Compute enforces its password requirements when provisioning the VM. Review the estimated cost in the guide and confirm the deployment in Azure. The form creates a subscription-level deployment stack using the pinned lab template and the region's latest Marketplace image. It requires a fresh lab group for the selected username. For a retained empty owned group, use Cloud Shell Create. Either method supports the launcher's Verify and Destroy actions.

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
