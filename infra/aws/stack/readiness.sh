#!/bin/bash
# GET /decks runs a query, so it proves the database path. /health does not.
set -u
. /opt/techcards/.env

ready=0
if curl -fsS --max-time 10 -o /dev/null "http://127.0.0.1:8000/decks?limit=1" 2>/dev/null; then
  ready=1
fi

if [ "$#" -eq 0 ]; then
  aws cloudwatch put-metric-data --region "$AWS_REGION" --namespace TechCards \
    --metric-name Ready --dimensions "Pilot=$PILOT_NAME" --value "$ready"
fi
[ "$ready" -eq 1 ]
