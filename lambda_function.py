import base64
import json
import os
import re
import urllib.parse
import urllib.request
from io import BytesIO

import boto3
from pypdf import PdfReader


REGION = os.getenv("AWS_REGION", "us-east-1")
SUPABASE_URL = os.environ["SUPABASE_URL"].rstrip("/")
bedrock = boto3.client("bedrock-runtime", region_name=REGION)
SUPABASE_SECRET_ARN = os.getenv("SUPABASE_SECRET_ARN")
if SUPABASE_SECRET_ARN:
    secretsmanager = boto3.client("secretsmanager", region_name=REGION)
    SUPABASE_KEY = secretsmanager.get_secret_value(
        SecretId=SUPABASE_SECRET_ARN
    )["SecretString"]
else:
    SUPABASE_KEY = os.environ["SUPABASE_SERVICE_KEY"]


def supabase_request(path, method="GET", body=None, content_type="application/json"):
    data = json.dumps(body).encode() if body is not None else None
    request = urllib.request.Request(
        f"{SUPABASE_URL}{path}",
        data=data,
        method=method,
        headers={
            "apikey": SUPABASE_KEY,
            "authorization": f"Bearer {SUPABASE_KEY}",
            "content-type": content_type,
        },
    )
    with urllib.request.urlopen(request, timeout=60) as result:
        return result.read()


def embed(text):
    result = bedrock.invoke_model(
        modelId="amazon.titan-embed-text-v2:0",
        body=json.dumps({"inputText": text, "dimensions": 256, "normalize": True}),
    )
    return json.loads(result["body"].read())["embedding"]


def chunks(text, size=1000, overlap=150):
    start = 0
    while start < len(text):
        part = text[start : start + size].strip()
        if part:
            yield part
        if start + size >= len(text):
            break
        start += size - overlap


def ingest_pdf(path):
    if not isinstance(path, str):
        return response(400, {"error": "Invalid PDF path."})
    match = re.fullmatch(
        r"pdf/([0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12})\.pdf",
        path,
    )
    if not match:
        return response(400, {"error": "Invalid PDF path."})

    pdf = supabase_request(
        f"/storage/v1/object/pdfs/{urllib.parse.quote(path, safe='/')}"
    )
    if len(pdf) > 5 * 1024 * 1024:
        return response(400, {"error": "PDF must be smaller than 5 MB."})
    if not pdf.startswith(b"%PDF"):
        return response(400, {"error": "The uploaded file is not a valid PDF."})

    reader = PdfReader(BytesIO(pdf))
    records = []
    source_id = match.group(1)
    for page_number, page in enumerate(reader.pages, start=1):
        for text in chunks(page.extract_text() or ""):
            records.append(
                {
                    "content": text,
                    "metadata": {"page": page_number, "source": source_id},
                    "embedding": embed(text),
                }
            )

    if not records:
        return response(400, {"error": "No readable text found in this PDF."})

    supabase_request("/rest/v1/documents", method="POST", body=records)
    return response(200, {"message": f"Indexed {len(records)} text chunks."})


def answer_question(question, source_id):
    matches = json.loads(
        supabase_request(
            "/rest/v1/rpc/match_documents",
            method="POST",
            body={
                "query_embedding": embed(question),
                "query_source": source_id,
                "match_count": 3,
            },
        )
    )
    if not matches:
        return response(200, {"answer": "No PDF content has been indexed yet."})

    excerpts = "\n\n".join(
        f"[Page {item['metadata']['page']}] {item['content']}" for item in matches
    )
    result = bedrock.converse(
        modelId="amazon.nova-lite-v1:0",
        messages=[
            {
                "role": "user",
                "content": [
                    {
                        "text": (
                            "Answer using only these document excerpts. If they "
                            "do not contain the answer, say so.\n\n"
                            f"Excerpts:\n{excerpts}\n\nQuestion: {question}"
                        )
                    }
                ],
            }
        ],
    )
    text = result["output"]["message"]["content"][0]["text"]
    return response(200, {"answer": text})


def lambda_handler(event, context):
    body = event.get("body") or "{}"
    if event.get("isBase64Encoded"):
        body = base64.b64decode(body).decode("utf-8")
    try:
        data = json.loads(body)
    except json.JSONDecodeError:
        return response(400, {"error": "Request body must be valid JSON."})

    if not isinstance(data, dict):
        return response(400, {"error": "Request body must be a JSON object."})
    if data.get("action") == "ingest":
        return ingest_pdf(data.get("path", ""))
    if data.get("action") == "ask":
        question = data.get("question", "")
        if not isinstance(question, str):
            return response(400, {"error": "Question must be text."})
        question = question.strip()
        source_id = data.get("source_id", "")
        if not question:
            return response(400, {"error": "Enter a question."})
        if not isinstance(source_id, str) or not re.fullmatch(
            r"[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}",
            source_id,
        ):
            return response(400, {"error": "Upload a PDF before asking questions."})
        return answer_question(question, source_id)
    return response(400, {"error": "Action must be 'ingest' or 'ask'."})


def response(status, data):
    return {
        "statusCode": status,
        "headers": {
            "content-type": "application/json",
            "access-control-allow-origin": "*",
        },
        "body": json.dumps(data),
    }
