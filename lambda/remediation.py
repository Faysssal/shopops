import json
import os
import uuid
from datetime import datetime, timezone
import boto3

dynamodb = boto3.resource("dynamodb")
s3 = boto3.client("s3")

TABLE_NAME = os.environ["DYNAMODB_TABLE"]
S3_BUCKET = os.environ["S3_BUCKET"]


def lambda_handler(event, context):
    table = dynamodb.Table(TABLE_NAME)
    processed = []

    records = event.get("Records", [])
    if not records:
        records = [{"Sns": {"Subject": "Manual Test", "Message": json.dumps(event)}}]

    for record in records:
        sns_data = record.get("Sns", {})
        raw_message = sns_data.get("Message", "{}")
        subject = sns_data.get("Subject", "ShopOps CloudWatch Alarm")

        try:
            parsed_msg = json.loads(raw_message)
        except (TypeError, json.JSONDecodeError):
            parsed_msg = {"raw": str(raw_message)}

        now = datetime.now(timezone.utc)
        incident_id = f"inc-{now.strftime('%Y%m%d%H%M%S')}-{uuid.uuid4().hex[:8]}"

        incident = {
            "id": incident_id,
            "timestamp": now.isoformat(),
            "subject": subject,
            "alarm_name": parsed_msg.get("AlarmName", "shopops-eks-node-high-cpu"),
            "new_state": parsed_msg.get("NewStateValue", "ALARM"),
            "reason": parsed_msg.get("NewStateReason", "Triggered via SNS"),
            "region": parsed_msg.get("Region", os.environ.get("AWS_REGION", "us-east-1")),
            "source": "CloudWatch->SNS->Lambda",
            "details": json.dumps(parsed_msg),
        }

        # 1. Log incident into DynamoDB ('shopops-incidents')
        table.put_item(Item=incident)

        # 2. Archive JSON report into S3
        s3_key = f"incidents/{now.strftime('%Y-%m-%d')}/{incident_id}.json"
        s3.put_object(
            Bucket=S3_BUCKET,
            Key=s3_key,
            Body=json.dumps(incident, indent=2).encode("utf-8"),
            ContentType="application/json",
        )

        print(f"Incident {incident_id} logged to DynamoDB ({TABLE_NAME}) and S3 (s3://{S3_BUCKET}/{s3_key})")
        processed.append({"incident_id": incident_id, "s3_key": s3_key})

    return {
        "statusCode": 200,
        "body": json.dumps({"processed": processed}),
    }
