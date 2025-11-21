#!/bin/bash

# Database credentials
DB_USER="postgres"
DB_PASS="postgres"
DB_HOST="localhost"
DB_PORT="5432"
DB_NAME="rustingester"

# SQL command to truncate tables
SQL_CMD="TRUNCATE conversations CASCADE;"

echo "🧹 Cleaning up database..."
PGPASSWORD=$DB_PASS psql -h $DB_HOST -p $DB_PORT -U $DB_USER -d $DB_NAME -c "$SQL_CMD"

if [ $? -eq 0 ]; then
    echo "✅ Database cleared successfully!"
else
    echo "❌ Failed to clear database."
fi
