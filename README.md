# PDF Q&A — AWS SBG PICT

Upload a PDF and ask questions about it. The browser uses Supabase Storage;
AWS Lambda and Bedrock index the document and generate answers.

> **Workshop demo:** AWS and Supabase usage may cost money. The upload policy
> and Lambda URL are public. Use non-sensitive PDFs and do not expose this
> demo publicly.

## Requirements

- Windows 10/11 and PowerShell with `winget`
- Python 3.12, Terraform 1.5+, and AWS CLI
- An AWS account with permission to create IAM roles, Lambda functions,
  Function URLs, and Secrets Manager secrets
- A Supabase project
- Bedrock access to `amazon.titan-embed-text-v2:0` and
  `amazon.nova-lite-v1:0` in the same AWS region

The Lambda package needs `pypdf` from `requirements.txt`; AWS Lambda provides
`boto3`.

## 1. Download the project and install tools

Download and extract this repository. Open PowerShell in its root folder and
install the tools:

```powershell
winget install --exact --id Python.Python.3.12
winget install --exact --id Hashicorp.Terraform
winget install --exact --id Amazon.AWSCLI
```

Close and reopen PowerShell, then verify:

```powershell
py -3.12 --version
terraform -version
aws --version
```

## 2. Configure AWS CLI credentials

Create an access key for an IAM user authorized to deploy these resources.
In the AWS Console, go to **IAM → Users → your user → Security credentials →
Create access key → Command Line Interface (CLI)**. Do not use root-account
keys. The IAM identity needs `iam:PassRole` and permissions to manage the
Lambda, IAM role, Function URL, Secrets Manager, and Bedrock model access.

Run this and enter the Access Key ID, Secret Access Key, default region
(for example `us-east-1`), and `json` when prompted:

```powershell
aws configure
aws configure get region
aws sts get-caller-identity
```

Check that the region is the one you plan to use and that the last command
shows the AWS account you intend to use. Terraform uses the AWS CLI's default
profile. Never paste AWS credentials into project files or commit them.

## 3. Set up Supabase

1. Create a Supabase project.
2. In **SQL Editor**, run [supabase.sql](./supabase.sql) once. Skip this if
   you already ran it for this project.
3. In **Storage**, create a **private** bucket named `pdfs`; set a 5 MB limit
   and allow `application/pdf`.
4. From **Project Settings → API Keys**, copy the project URL and the
   browser-safe anon/publishable key. Keep the service-role key private; add
   it to AWS Secrets Manager in step 6.

## 4. Set up Bedrock model access

Do this in the same AWS account and region you configured for the AWS CLI.
This project uses `us-east-1` by default; both models are available there.
If you choose another region, verify both models are available and use that
region in every step below.

1. Sign in to the [AWS Console](https://console.aws.amazon.com/) with the
   account you checked using `aws sts get-caller-identity`.
2. Use the region selector in the top-right corner to choose `us-east-1`
   (N. Virginia), or your chosen supported region.
3. Open **Amazon Bedrock**. In the left menu, choose **Model catalog**.
4. Search for **Titan Text Embeddings V2**. Open the model and confirm its
   model ID is `amazon.titan-embed-text-v2:0`. Choose **Open in playground**,
   enter a short test sentence, and run it.
5. Return to **Model catalog** and search for **Nova Lite**. Confirm its model
   ID is `amazon.nova-lite-v1:0`. Open its chat playground, enter a short
   prompt such as `Reply with READY`, and run it.
6. If AWS displays terms or an access prompt, review and accept it. In
   commercial AWS regions, most Bedrock models become available on first use;
   you may not see a separate “Enable model access” button. These test calls
   may incur a small charge.

See the AWS model cards for [Titan Text Embeddings V2](https://docs.aws.amazon.com/bedrock/latest/userguide/model-card-amazon-titan-text-embeddings-v2.html)
and [Nova Lite](https://docs.aws.amazon.com/bedrock/latest/userguide/model-card-amazon-nova-lite.html)
for region availability and model details.

If a model call returns `AccessDeniedException` or an AWS Marketplace
permission error, ask your AWS administrator to check model availability,
account/payment prerequisites, and first-use permissions for the IAM
identity making the initial call:
`aws-marketplace:Subscribe`, `aws-marketplace:Unsubscribe`, and
`aws-marketplace:ViewSubscriptions`. The Lambda role created by Terraform
also needs `bedrock:InvokeModel`; Terraform grants that permission for these
two model IDs. See AWS's
[model access guide](https://docs.aws.amazon.com/bedrock/latest/userguide/model-access.html).

## 5. Prepare the project files

These files are already included in the repository. If you are creating them
manually, use the following contents.

Create `.gitignore` in the project root:

```gitignore
# Local credentials and configuration
.env
.env.*

# Python environments, caches, and bytecode
.venv/
venv/
__pycache__/
*.py[cod]

# Lambda build outputs
package/
function.zip

# Local Terraform cache, state, and variable files
.terraform/
*.tfstate
*.tfstate.*
*.tfvars
*.tfvars.json
crash.log
crash.*.log
```

Keep `infra/aws/.terraform.lock.hcl` in the repository; it pins the AWS
provider version. The Lambda dependency file `requirements.txt` contains:

```text
pypdf
```

No `.env` file is needed. The browser values go in `config.js`, AWS
credentials go through `aws configure`, and the Supabase service-role key
goes in Secrets Manager.

## 6. Package and deploy AWS resources

Run these commands from the project root. Replace the region and Supabase
project ID with the same region and project used above:

```powershell
if (Test-Path package) { Remove-Item package -Recurse -Force }
if (Test-Path function.zip) { Remove-Item function.zip -Force }
New-Item -ItemType Directory package | Out-Null
py -3.12 -m pip install -r requirements.txt -t package
Copy-Item lambda_function.py package\
Compress-Archive -Path package\* -DestinationPath function.zip
Set-Location infra\aws
terraform init
terraform apply -var="aws_region=us-east-1" -var="supabase_url=https://YOUR_PROJECT_ID.supabase.co"
```

Review the Terraform plan and type `yes` to create the resources. Get the
outputs:

```powershell
terraform output -raw function_url
terraform output -raw supabase_secret_arn
```

In AWS Secrets Manager, open the secret from the second command and save the
Supabase **service-role key as plain text**. Never put this key in
`config.js`, Terraform variables, or Git.

## 7. Configure and run the app

Edit [config.js](./config.js) and replace all three placeholder strings:

```javascript
window.APP_CONFIG = {
  API_URL: "PASTE_FUNCTION_URL_HERE",
  SUPABASE_URL: "https://YOUR_PROJECT_ID.supabase.co",
  SUPABASE_ANON_KEY: "PASTE_BROWSER_SAFE_ANON_KEY_HERE",
};
```

Open a new PowerShell window in the project root and start the local web
server:

```powershell
py -3.12 -m http.server 8000
```

Open <http://localhost:8000>, choose a text-based PDF under 5 MB, and ask a
question. Keep the server window open.

## Common fixes

- **A command is not recognized:** reopen PowerShell after installing tools.
- **`winget` is not recognized:** install or update **App Installer** from
  the Microsoft Store, then reopen PowerShell.
- **AWS credentials or access denied:** rerun `aws configure` and verify the
  account with `aws sts get-caller-identity`; check IAM permissions.
- **Bedrock access denied:** enable both models in the same region used by
  Terraform.
- **PDF upload fails:** check the private `pdfs` bucket, its size/type
  limits, the SQL policy, and the values in `config.js`.
- **Lambda cannot access Supabase:** check that the service-role key was saved
  as plain text in the Terraform-created secret.

## Clean up

From `infra\aws`, run `terraform destroy` to remove the AWS resources. Remove
uploaded PDFs and indexed rows from Supabase separately.
