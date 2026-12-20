# PDF Q&A workshop

Upload a PDF and ask questions about it. Supabase stores the PDF and extracted
text; AWS Lambda and Bedrock process the document and generate answers.

This workshop creates AWS resources and a public, unauthenticated endpoint.
Usage may incur charges. Use test documents only; do not expose this demo
publicly.

## Keep the repo safe

[.gitignore](./.gitignore) excludes local `.env` files, Python caches,
`package/`, `function.zip`, and Terraform state/variable files. Keep
`infra/aws/.terraform.lock.hcl` in the repo so Terraform uses the selected AWS
provider version. Before pushing, run `git status --short` and make sure no
credentials or local state files are staged. Never force-add AWS or Supabase
secrets.

## 1. Install the tools (Windows)

Open PowerShell and run:

```powershell
winget install --exact --id Python.Python.3.12
winget install --exact --id Hashicorp.Terraform
winget install --exact --id Amazon.AWSCLI
```

Close and reopen PowerShell, then check:

```powershell
py -3.12 --version
terraform -version
aws --version
```

Open PowerShell in the downloaded project folder for the remaining steps.

## 2. Configure AWS access

Create an IAM access key for a workshop user in the AWS Console: **IAM →
Users → your user → Security credentials → Create access key**. Do not use
root-account keys. The IAM user needs permission to create Lambda and IAM
resources (including `iam:PassRole`), Secrets Manager secrets, and Lambda
Function URLs.

Configure the AWS CLI's default profile. Run this command and enter your
Access Key ID, Secret Access Key, the Bedrock region (for example,
`us-east-1`), and `json` when prompted:

```powershell
aws configure
aws configure list
aws sts get-caller-identity
```

The last command should show the AWS account you intend to use. Terraform
automatically uses these default-profile credentials. Never put AWS keys in
project files or share them; `aws configure` stores them in your Windows user
profile.

## 3. Set up Supabase

1. Create a Supabase project.
2. In **SQL Editor**, run [supabase.sql](./supabase.sql) once. Skip this if
   you already ran it for this project.
3. In **Storage**, create a **private** bucket named `pdfs`; set a 5 MB size
   limit and allow `application/pdf`.
4. From **Project Settings → API Keys**, copy the project URL and the
   browser-safe anon/publishable key. Keep the service-role key private; you
   will add it to AWS Secrets Manager later.

## 4. Enable Bedrock models

In the AWS Console, open **Amazon Bedrock** in your selected region and enable
access to `amazon.titan-embed-text-v2:0` and `amazon.nova-lite-v1:0`.

## 5. Package and deploy

From the project folder, run:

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

Replace `us-east-1` and `YOUR_PROJECT_ID` with your region and Supabase project
ID. Review Terraform's plan and type `yes` when prompted. Copy the
`function_url` and `supabase_secret_arn` outputs.

In AWS Secrets Manager, open the secret matching `supabase_secret_arn` and set
its value to the Supabase **service-role key as plain text**. Do not put this
key in `config.js` or Terraform variables.

## 6. Configure and run the app

Edit [config.js](./config.js) and fill in:

- `API_URL`: the Terraform `function_url` output
- `SUPABASE_URL`: your Supabase project URL
- `SUPABASE_ANON_KEY`: your browser-safe anon/publishable key

Open a new PowerShell window in the project folder and start a local web
server:

```powershell
py -3.12 -m http.server 8000
```

Open <http://localhost:8000>, upload a text-based PDF under 5 MB, and ask a
question. Keep the PowerShell window open while using the app.

## Common fixes

- **A command is not recognized:** reopen PowerShell after installing tools.
- **`winget` is not recognized:** install or update **App Installer** from the
  Microsoft Store, then reopen PowerShell.
- **AWS credentials or access denied:** rerun `aws configure`; check the
  selected AWS account and IAM permissions with `aws sts get-caller-identity`.
- **Bedrock access denied:** enable both models in the same region used by
  Terraform.
- **Upload fails:** check the `pdfs` bucket, its size/type limits, the SQL
  policy, and the URL/key in `config.js`.
- **Lambda cannot access Supabase:** confirm the service-role key was saved as
  plain text in the Terraform-created Secrets Manager secret.

## When finished

From `infra\aws`, run `terraform destroy` to remove the AWS resources. Remove
uploaded PDFs and indexed rows from Supabase separately.
