#!/bin/bash
# Deploy projects to Linux Ignition Gateway
# This script deploys all projects in the projects/ folder to the Linux Ignition server

set -e

LINUX_GATEWAY_URL="${LINUX_GATEWAY_URL}"
LINUX_GATEWAY_API_KEY="${LINUX_GATEWAY_API_KEY}"
LINUX_GATEWAY_USER="${LINUX_GATEWAY_USER}"
LINUX_GATEWAY_PASS="${LINUX_GATEWAY_PASS}"

echo "=========================================="
echo "🔧 Linux Ignition Gateway Deployment"
echo "=========================================="

# Validate credentials
if [ -z "$LINUX_GATEWAY_URL" ] || [ -z "$LINUX_GATEWAY_API_KEY" ]; then
  echo "❌ ERROR: Missing Linux Gateway credentials"
  echo "Required environment variables:"
  echo "  - LINUX_GATEWAY_URL"
  echo "  - LINUX_GATEWAY_API_KEY"
  echo "  - LINUX_GATEWAY_USER (optional)"
  echo "  - LINUX_GATEWAY_PASS (optional)"
  exit 1
fi

echo "🔗 Connecting to Linux Gateway: $LINUX_GATEWAY_URL"
echo ""

# Check if projects folder exists
if [ ! -d "projects" ]; then
  echo "❌ ERROR: projects folder not found"
  exit 1
fi

# Get list of projects
PROJECT_COUNT=$(find projects -maxdepth 1 -type d -not -name "projects" | wc -l)

if [ "$PROJECT_COUNT" -eq 0 ]; then
  echo "⚠️  WARNING: No projects found in projects/ folder"
  exit 0
fi

echo "📋 Found $PROJECT_COUNT project(s) to deploy"
echo ""

# Deploy each project
DEPLOYED=0
FAILED=0

for dir in projects/*/; do
  if [ -d "$dir" ]; then
    PROJECT_NAME=$(basename "$dir")
    echo "━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━"
    echo "📦 Deploying: $PROJECT_NAME"
    echo "━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━"
    
    # Method 1: Using Ignition's REST API (recommended)
    RESPONSE=$(curl -s -X POST \
      -H "Authorization: Bearer $LINUX_GATEWAY_API_KEY" \
      -H "Content-Type: application/json" \
      -d "{\"project\": \"$PROJECT_NAME\", \"timestamp\": \"$(date -u +%Y-%m-%dT%H:%M:%SZ)\"}" \
      "$LINUX_GATEWAY_URL/api/projects/$PROJECT_NAME/deploy" \
      --write-out "\n%{http_code}")
    
    HTTP_CODE=$(echo "$RESPONSE" | tail -n1)
    BODY=$(echo "$RESPONSE" | head -n-1)
    
    if [ "$HTTP_CODE" -eq 200 ] || [ "$HTTP_CODE" -eq 201 ]; then
      echo "✅ SUCCESS: $PROJECT_NAME deployed"
      DEPLOYED=$((DEPLOYED + 1))
    else
      echo "❌ FAILED: $PROJECT_NAME deployment failed (HTTP $HTTP_CODE)"
      echo "Response: $BODY"
      FAILED=$((FAILED + 1))
    fi
    echo ""
  fi
done

echo "=========================================="
echo "📊 Deployment Summary"
echo "=========================================="
echo "✅ Deployed: $DEPLOYED"
echo "❌ Failed: $FAILED"
echo "=========================================="

if [ "$FAILED" -gt 0 ]; then
  exit 1
fi

echo "🎉 All projects deployed to Linux successfully!"
exit 0
