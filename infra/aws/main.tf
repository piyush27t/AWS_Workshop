terraform {
  required_version = ">= 1.5.0"

  required_providers {
    aws = {
      source  = "hashicorp/aws"
      version = "~> 6.0"
    }
  }
}

provider "aws" {
  region = var.aws_region
}

variable "aws_region" {
  description = "AWS region for Lambda and Bedrock."
  type        = string
  default     = "us-east-1"
}

variable "lambda_function_name" {
  description = "Name for the workshop Lambda function."
  type        = string
  default     = "sbg-pdf-qa"
}

variable "lambda_zip_path" {
  description = "Path to the packaged Lambda deployment archive."
  type        = string
  default     = "../../function.zip"
}

variable "supabase_url" {
  description = "URL of the Supabase project."
  type        = string
}

resource "aws_iam_role" "lambda" {
  name = "${var.lambda_function_name}-execution"

  assume_role_policy = jsonencode({
    Version = "2012-10-17"
    Statement = [{
      Effect = "Allow"
      Principal = {
        Service = "lambda.amazonaws.com"
      }
      Action = "sts:AssumeRole"
    }]
  })
}

resource "aws_iam_role_policy_attachment" "lambda_logs" {
  role       = aws_iam_role.lambda.name
  policy_arn = "arn:aws:iam::aws:policy/service-role/AWSLambdaBasicExecutionRole"
}

resource "aws_secretsmanager_secret" "supabase_service_key" {
  name        = "${var.lambda_function_name}/supabase-service-key"
  description = "Supabase service-role key used by the PDF Q&A Lambda."
}

resource "aws_iam_role_policy" "lambda_access" {
  name = "${var.lambda_function_name}-access"
  role = aws_iam_role.lambda.id

  policy = jsonencode({
    Version = "2012-10-17"
    Statement = [
      {
        Effect   = "Allow"
        Action   = ["secretsmanager:GetSecretValue"]
        Resource = aws_secretsmanager_secret.supabase_service_key.arn
      },
      {
        Effect = "Allow"
        Action = ["bedrock:InvokeModel"]
        Resource = [
          "arn:aws:bedrock:${var.aws_region}::foundation-model/amazon.titan-embed-text-v2:0",
          "arn:aws:bedrock:${var.aws_region}::foundation-model/amazon.nova-lite-v1:0"
        ]
      }
    ]
  })
}

resource "aws_lambda_function" "pdf_qa" {
  function_name    = var.lambda_function_name
  role             = aws_iam_role.lambda.arn
  runtime          = "python3.12"
  handler          = "lambda_function.lambda_handler"
  filename         = var.lambda_zip_path
  source_code_hash = filebase64sha256(var.lambda_zip_path)
  timeout          = 120
  memory_size      = 512

  environment {
    variables = {
      SUPABASE_URL        = var.supabase_url
      SUPABASE_SECRET_ARN = aws_secretsmanager_secret.supabase_service_key.arn
    }
  }

  depends_on = [
    aws_iam_role_policy_attachment.lambda_logs,
    aws_iam_role_policy.lambda_access
  ]
}

resource "aws_lambda_function_url" "pdf_qa" {
  function_name      = aws_lambda_function.pdf_qa.function_name
  authorization_type = "NONE"

  cors {
    allow_origins = ["*"]
    allow_methods = ["POST"]
    allow_headers = ["content-type"]
    max_age       = 86400
  }
}

resource "aws_lambda_permission" "function_url" {
  statement_id           = "AllowPublicFunctionUrl"
  action                 = "lambda:InvokeFunctionUrl"
  function_name          = aws_lambda_function.pdf_qa.function_name
  principal              = "*"
  function_url_auth_type = "NONE"
}

resource "aws_lambda_permission" "function_url_invoke" {
  statement_id             = "AllowPublicFunctionUrlInvoke"
  action                   = "lambda:InvokeFunction"
  function_name            = aws_lambda_function.pdf_qa.function_name
  principal                = "*"
  invoked_via_function_url = true
}

output "function_url" {
  description = "Public HTTPS endpoint for the browser app."
  value       = aws_lambda_function_url.pdf_qa.function_url
}

output "supabase_secret_arn" {
  description = "Secret Manager ARN; enter the Supabase service-role key as its secret value."
  value       = aws_secretsmanager_secret.supabase_service_key.arn
}
