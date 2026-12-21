#!/bin/sh
#
#  ci_post_clone.sh
#  KitchenOS
#
#  Created by Daniel Gergely on 4/10/26.
#
#  Runs automatically in Xcode Cloud after cloning the repo. Config.xcconfig is
#  not in version control, so it is rebuilt here from the workflow's environment
#  variables.
#
#  The names written below must match the $(...) placeholders in
#  KitchenOS/Info.plist, which is what Secrets (ConfigService.swift) reads. A
#  name that doesn't match resolves to an empty string rather than failing the
#  build, so a typo ships a silently broken integration — writing SUPABASE_KEY
#  where Info.plist wants SUPABASE_PUBLISHABLE_KEY did exactly that to the
#  Recipe Store. Hence the explicit check at the end.
#
#  No AI key or admin password goes into the app: cloud AI and store publishing
#  run through the mealos-api Worker (worker/), which holds those secrets.
#

set -eu

echo "🚀 Running ci_post_clone.sh"
echo "Building Config.xcconfig from Xcode Cloud environment variables..."

# The script runs inside ci_scripts/, so go up to the repository root.
cd ..

# Accept either name for the Supabase key, since the workflow's variable was
# originally called SUPABASE_KEY.
SUPABASE_PUBLISHABLE_KEY="${SUPABASE_PUBLISHABLE_KEY:-${SUPABASE_KEY:-}}"

cat <<EOF > KitchenOS/Config.xcconfig
SUPABASE_URL = ${SUPABASE_URL:-}
SUPABASE_PUBLISHABLE_KEY = ${SUPABASE_PUBLISHABLE_KEY}
EOF

# Fail loudly if a required variable was missing, instead of shipping an empty key.
missing=""
for key in SUPABASE_URL SUPABASE_PUBLISHABLE_KEY; do
    if ! grep -qE "^${key} = .+" KitchenOS/Config.xcconfig; then
        missing="${missing} ${key}"
    fi
done

if [ -n "${missing}" ]; then
    echo "❌ Empty value(s) for:${missing}"
    echo "   Set them in the Xcode Cloud workflow's environment variables."
    exit 1
fi

echo "✅ Config.xcconfig created successfully!"
