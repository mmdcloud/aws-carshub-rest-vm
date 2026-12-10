import json
import os
from urllib.parse import unquote_plus

import boto3
import pymysql

s3 = boto3.client("s3", region_name=os.environ.get("REGION", "us-east-1"))


# Function to get secrets from AWS Secrets Manager
def get_secret():
    secret_name = os.environ["SECRET_NAME"]
    region_name = os.environ["REGION"]

    session = boto3.session.Session()
    client = session.client("secretsmanager", region_name=region_name)

    get_secret_value_response = client.get_secret_value(SecretId=secret_name)
    secret = json.loads(get_secret_value_response["SecretString"])

    return secret["username"], secret["password"]


# Function to create a database connection
def get_db_connection(username, password):
    # Enable TLS so MySQL 8.4 caching_sha2_password authenticates over the
    # encrypted channel without requiring the external cryptography package.
    return pymysql.connect(
        host=os.environ["DB_HOST"],
        user=username,
        password=password,
        database=os.environ["DB_NAME"],
        ssl={"verify_mode": False},
    )


def has_timestamp_columns(connection, table_name):
    with connection.cursor() as cursor:
        cursor.execute(
            """
            SELECT COUNT(*)
            FROM information_schema.columns
            WHERE table_schema = %s
              AND table_name = %s
              AND column_name IN ('createdAt', 'updatedAt')
            """,
            (os.environ["DB_NAME"], table_name),
        )
        return cursor.fetchone()[0] == 2


def insertQuery(connection, path, metadata, include_timestamps=False):
    with connection.cursor() as cursor:
        if include_timestamps:
            sql = (
                "INSERT INTO InventoryImages "
                "(inventoryId, path, type, description, createdAt, updatedAt) "
                "VALUES (%s, %s, %s, %s, NOW(), NOW())"
            )
        else:
            sql = (
                "INSERT INTO InventoryImages (inventoryId, path, type, description) "
                "VALUES (%s, %s, %s, %s)"
            )
        values = (
            metadata["inventoryid"],
            path,
            metadata.get("typeofdocument", ""),
            metadata.get("descriptionofdocument", ""),
        )
        cursor.execute(sql, values)
        connection.commit()


def lambda_handler(event, context):
    username, password = get_secret()
    connection = get_db_connection(username, password)
    table_name = "InventoryImages"

    try:
        include_timestamps = has_timestamp_columns(connection, table_name)

        for sqs_record in event.get("Records", []):
            body = json.loads(sqs_record["body"])

            # Ignore S3 bucket notification verification events
            if body.get("Event") == "s3:TestEvent":
                continue

            for s3_record in body.get("Records", []):
                bucket = s3_record["s3"]["bucket"]["name"]
                filename = unquote_plus(s3_record["s3"]["object"]["key"])

                # Skip empty folder prefix markers (e.g., images/, documents/)
                if filename.endswith("/"):
                    continue

                response = s3.head_object(Bucket=bucket, Key=filename)
                metadata = response.get("Metadata", {})

                if "inventoryid" not in metadata:
                    print(
                        f"Skipping object without inventoryid metadata: s3://{bucket}/{filename}"
                    )
                    continue

                insertQuery(connection, filename, metadata, include_timestamps)

        return {
            "statusCode": 200,
            "body": "Records processed successfully",
        }
    finally:
        connection.close()
