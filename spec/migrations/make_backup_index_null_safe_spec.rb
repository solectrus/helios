require Rails.root.join('db/migrate/20261230060000_make_backup_index_null_safe')

RSpec.describe MakeBackupIndexNullSafe do
  def insert_backup(filename, **coords)
    Backup.create!(filename:, bytes: 1, created_at: Time.current, destination: 'local', **coords)
  end

  def migrate(direction)
    ActiveRecord::Migration.suppress_messages { described_class.new.public_send(direction) }
  end

  before { migrate(:down) }

  it 'keeps one row per backup and rejects a second one afterwards' do
    first = insert_backup('solectrus-backup-20260508-110000.tar')
    insert_backup('solectrus-backup-20260508-110000.tar')
    other = insert_backup('solectrus-backup-20260508-110001.tar')
    external = insert_backup('solectrus-backup-20260508-110000.tar', destination: 'external', external_path: '/mnt/a')

    migrate(:up)

    expect(Backup.ids).to contain_exactly(first.id, other.id, external.id)
    expect { insert_backup('solectrus-backup-20260508-110000.tar') }.to raise_error(ActiveRecord::RecordNotUnique)
  end
end
