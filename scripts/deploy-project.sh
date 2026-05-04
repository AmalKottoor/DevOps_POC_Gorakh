#!/bin/bash
set -e

ENVIRONMENT_INPUT=$1
PROJECT_SOURCE=$2

if [ -z "$ENVIRONMENT_INPUT" ] || [ -z "$PROJECT_SOURCE" ]; then
  echo "Usage: ./deploy.sh <environment> <project_zip|project_dir|projects_folder>"
  exit 1
fi

# ─── Environment selection ─────────────────────────────────────────
case "$ENVIRONMENT_INPUT" in
  local) ENV="local"; PREFIX="LOCAL" ;;
  dev|development) ENV="dev"; PREFIX="DEV" ;;
  staging) ENV="staging"; PREFIX="STAGING" ;;
  prod|production) ENV="prod"; PREFIX="PROD" ;;
  *) echo "Invalid environment"; exit 1 ;;
esac

# ─── Gateway config ────────────────────────────────────────────────
GATEWAY_URL="$(eval echo \$${PREFIX}_GATEWAY_URL)"
API_KEY="$(eval echo \$${PREFIX}_GATEWAY_API_KEY)"
USER="$(eval echo \$${PREFIX}_GATEWAY_USER)"
PASS="$(eval echo \$${PREFIX}_GATEWAY_PASS)"

if [ -z "$GATEWAY_URL" ]; then
  echo "Missing gateway URL"
  exit 1
fi

AUTH=""
if [ -n "$API_KEY" ]; then
  AUTH="-H X-Ignition-API-Token:$API_KEY"
elif [ -n "$USER" ] && [ -n "$PASS" ]; then
  AUTH="-u $USER:$PASS"
else
  echo "No authentication found"
  exit 1
fi

# ─── Build project list ────────────────────────────────────────────
PROJECTS=()

if [ -f "$PROJECT_SOURCE" ] && [[ "$PROJECT_SOURCE" == *.zip ]]; then
  PROJECTS+=("$PROJECT_SOURCE")

elif [ -d "$PROJECT_SOURCE" ]; then
  if [ -d "$PROJECT_SOURCE/ignition" ]; then
    PROJECTS+=("$PROJECT_SOURCE")
  else
    for p in "$PROJECT_SOURCE"/*; do
      [ -e "$p" ] && PROJECTS+=("$p")
    done
  fi
else
  echo "Invalid project source"
  exit 1
fi

echo "Deploying ${#PROJECTS[@]} project(s) to $ENV"

# ─── Tag hash check (once) ────────────────────────────────────────
TAGS_FILE="tags/default.json"
HASH_FILE="/tmp/tags_hash.txt"
DEPLOY_TAGS=false

if [ -f "$TAGS_FILE" ]; then
  NEW_HASH=$(sha256sum "$TAGS_FILE" | awk '{print $1}')
  OLD_HASH=$(cat "$HASH_FILE" 2>/dev/null || echo "")

  if [ "$NEW_HASH" != "$OLD_HASH" ]; then
    DEPLOY_TAGS=true
  fi

  echo "$NEW_HASH" > "$HASH_FILE"
fi

# ─── Deploy projects ──────────────────────────────────────────────
for P in "${PROJECTS[@]}"; do

  echo ""
  echo "Deploying: $P"

  if [ -f "$P" ] && [[ "$P" == *.zip ]]; then
    ZIP="$P"
    NAME=$(basename "$P" .zip)
  else
    NAME=$(basename "$P")
    ZIP="/tmp/${NAME}.zip"
    rm -f "$ZIP"
    cd "$P"
    zip -r "$ZIP" . > /dev/null
    cd - > /dev/null
  fi

  HTTP=$(curl -s -o /dev/null -w "%{http_code}" \
    $AUTH \
    -X POST "$GATEWAY_URL/system/project/import?project=$NAME&collisionPolicy=o" \
    -F "file=@$ZIP")

  if [ "$HTTP" != "200" ]; then
    echo "Project failed: $NAME"
    exit 1
  fi

  echo "Project deployed: $NAME"

done

# ─── Deploy tags once ──────────────────────────────────────────────
if [ "$DEPLOY_TAGS" = true ] && [ -f "$TAGS_FILE" ]; then
  echo ""
  echo "Deploying tags..."

  HTTP=$(curl -s -o /dev/null -w "%{http_code}" \
    $AUTH \
    -X POST "$GATEWAY_URL/system/tag/import?provider=default&collisionPolicy=o" \
    -H "Content-Type: application/json" \
    --data-binary @"$TAGS_FILE")

  if [ "$HTTP" != "200" ]; then
    echo "Tag deploy failed"
    exit 1
  fi

  echo "Tags deployed"
else
  echo "Tags unchanged, skipping"
fi

# ─── Health check ────────────────────────────────────────────────
sleep 10

if curl -s -f "$GATEWAY_URL/StatusPing" > /dev/null; then
  echo "Gateway OK"
else
  echo "Gateway NOT responding"
  exit 1
fi

echo "Deployment complete"
