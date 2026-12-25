# MLflow tracking server with the PostgreSQL driver.
# The official image does not include psycopg2, so a postgresql:// backend
# store fails at start with "No module named 'psycopg2'".
FROM ghcr.io/mlflow/mlflow:v3.19.0
RUN pip install --no-cache-dir psycopg2-binary==2.9.13
