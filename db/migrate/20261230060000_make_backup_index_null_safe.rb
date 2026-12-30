# SQLite treats NULLs in a unique index as distinct. The coordinates that a
# destination does not use are NULL, so the old index never rejected a row.
class MakeBackupIndexNullSafe < ActiveRecord::Migration[8.1]
  INDEX_NAME = 'index_backups_on_destination_and_filename'.freeze

  def up
    execute <<~SQL.squish
      DELETE FROM backups WHERE id NOT IN (
        SELECT MIN(id) FROM backups
        GROUP BY destination, external_path, s3_endpoint_url, s3_bucket, s3_prefix, filename
      )
    SQL

    remove_index :backups, name: INDEX_NAME
    add_index :backups,
              "destination, COALESCE(external_path, ''), COALESCE(s3_endpoint_url, ''), " \
              "COALESCE(s3_bucket, ''), COALESCE(s3_prefix, ''), filename",
              unique: true,
              name: INDEX_NAME
  end

  def down
    remove_index :backups, name: INDEX_NAME
    add_index :backups,
              %i[destination external_path s3_endpoint_url s3_bucket s3_prefix filename],
              unique: true,
              name: INDEX_NAME
  end
end
