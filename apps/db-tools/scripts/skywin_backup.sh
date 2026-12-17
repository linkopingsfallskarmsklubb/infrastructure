#!/bin/bash

DIR="$( cd "$( dirname "${BASH_SOURCE[0]}" )" && pwd )"
. "$DIR/lib_gcloud.sh"
. "$DIR/lib_mysql.sh"

file="skywin_backup.sql"
if ! export_database "$file"; then
  echo "Backup failed; not uploading." >&2
  exit 1
fi
upload_file "$file" "$SKYWIN_BACKUP_LOCATION/skywin-$(date +%Y%m%d-%H%M%S).sql"
