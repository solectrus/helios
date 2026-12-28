RSpec.describe PostgresqlUpgradeJob do
  after do
    Orchestration::ErrorStore.clear_all
    Orchestration::PendingOperations.clear_all
    Orchestration::StackStatus.reset!
  end

  describe '#perform' do
    context 'when the upgrade succeeds' do
      before { allow(Orchestration::PostgresqlUpgrade).to receive(:call).and_return(true) }

      it 'runs the upgrade and clears the pending flag' do
        Orchestration::PendingOperations.set('postgresql', :upgrade)

        described_class.perform_now

        expect(Orchestration::PostgresqlUpgrade).to have_received(:call)
        expect(Orchestration::PendingOperations.get('postgresql')).to be_nil
        expect(Orchestration::ErrorStore.get('postgresql')).to be_nil
      end
    end

    context 'when the upgrade fails' do
      before do
        allow(Orchestration::PostgresqlUpgrade).to receive(:call)
          .and_raise(Orchestration::PostgresqlUpgrade::UpgradeError, 'something went wrong')
      end

      it 'stores the error message and clears the pending flag' do
        Orchestration::PendingOperations.set('postgresql', :upgrade)

        described_class.perform_now

        expect(Orchestration::ErrorStore.get('postgresql')).to eq('something went wrong')
        expect(Orchestration::PendingOperations.get('postgresql')).to be_nil
      end
    end

    context 'when recovering an interrupted upgrade' do
      before do
        allow(Orchestration::PostgresqlUpgrade).to receive_messages(recover!: true, call: true)
      end

      it 'recovers instead of starting a new upgrade' do
        described_class.perform_now(recover: true)

        aggregate_failures do
          expect(Orchestration::PostgresqlUpgrade).to have_received(:recover!)
          expect(Orchestration::PostgresqlUpgrade).not_to have_received(:call)
        end
      end

      it 'stores what the recovery had to report' do
        allow(Orchestration::PostgresqlUpgrade).to receive(:recover!)
          .and_raise(Orchestration::PostgresqlUpgrade::UpgradeError, 'reverted to 17')

        described_class.perform_now(recover: true)

        expect(Orchestration::ErrorStore.get('postgresql')).to eq('reverted to 17')
      end
    end

    describe '.recover_later' do
      it 'does nothing when no upgrade was interrupted' do
        allow(Orchestration::PostgresqlUpgrade).to receive(:interrupted?).and_return(false)

        aggregate_failures do
          expect { described_class.recover_later }.not_to have_enqueued_job(described_class)
          expect(Orchestration::PendingOperations.get('postgresql')).to be_nil
        end
      end

      # Runs inside Puma's boot hook: HELIOS has to come up either way, since
      # it is the only way to reach the stack at all.
      it 'never takes the boot down' do
        allow(Orchestration::PostgresqlUpgrade).to receive(:interrupted?)
          .and_raise(StandardError, 'no data path')

        expect { described_class.recover_later }.not_to raise_error
      end

      # The pending flag is set synchronously so the first render after boot
      # cannot offer an upgrade for a database the recovery is taking over.
      it 'marks the service pending and enqueues the recovery' do
        allow(Orchestration::PostgresqlUpgrade).to receive(:interrupted?).and_return(true)

        aggregate_failures do
          expect { described_class.recover_later }
            .to have_enqueued_job(described_class).with(recover: true)
          expect(Orchestration::PendingOperations.get('postgresql')).to eq(:upgrade)
        end
      end
    end

    describe 'the row broadcast' do
      before do
        allow(Orchestration::PostgresqlUpgrade).to receive(:call).and_return(true)
        allow(Orchestration::Container).to receive_messages(invalidate_cache: nil, find: nil)
      end

      it 'pushes the updated row after the upgrade' do
        compose_service = instance_double(Compose::Service, helios?: false)
        collection = instance_double(Compose::ServiceCollection, find: compose_service,
                                                                 reject: [], all?: false, empty?: true)
        allow(Compose).to receive(:load).and_return(instance_double(Compose::File, services: collection))
        allow(Orchestration::ServiceBroadcaster).to receive(:broadcast_row)

        described_class.perform_now

        expect(Orchestration::ServiceBroadcaster).to have_received(:broadcast_row)
          .with('postgresql', hash_including(compose_service:))
      end

      # The upgrade itself already finished; a broadcast that cannot reach the
      # cable must not turn it into a failure.
      it 'swallows a failing broadcast' do
        allow(Compose).to receive(:load).and_raise(StandardError, 'no compose')

        expect { described_class.perform_now }.not_to raise_error
      end
    end

    describe 'the update pause' do
      before do
        allow(Orchestration::UpdatePause).to receive(:pause!)
        allow(Orchestration::UpdatePause).to receive(:resume_if_idle!)
        allow(Orchestration::UpdatePause).to receive(:update_running?).and_return(false)
      end

      it 'refuses the upgrade when the update still runs after the wait' do
        allow(Orchestration::UpdatePause).to receive(:update_running?).and_return(true)
        upgrade = Orchestration::PostgresqlUpgrade.new
        allow(Orchestration::PostgresqlUpgrade).to receive(:new).and_return(upgrade)
        allow(upgrade).to receive(:prepare!)
        allow(upgrade).to receive(:ensure_running!)

        described_class.perform_now

        aggregate_failures do
          expect(upgrade).not_to have_received(:prepare!)
          expect(Orchestration::PostgresqlUpgrade).not_to be_interrupted
          expect(Orchestration::ErrorStore.get('postgresql'))
            .to eq(I18n.t('orchestration.postgresql_upgrade.update_in_progress'))
        end
      end

      it 'holds it for the whole run' do
        allow(Orchestration::PostgresqlUpgrade).to receive(:call) do |&before_start|
          before_start.call
          expect(Orchestration::UpdatePause).to have_received(:pause!).with(:postgresql_upgrade)
          expect(Orchestration::UpdatePause).not_to have_received(:resume_if_idle!)
          true
        end

        described_class.perform_now

        expect(Orchestration::UpdatePause).to have_received(:resume_if_idle!)
      end

      it 'holds it for a recovery as well' do
        allow(Orchestration::PostgresqlUpgrade).to receive(:recover!) do
          expect(Orchestration::UpdatePause).to have_received(:pause!).with(:postgresql_upgrade)
        end

        described_class.perform_now(recover: true)

        expect(Orchestration::PostgresqlUpgrade).to have_received(:recover!)
      end

      it 'releases it only after the pending flag is cleared' do
        allow(Orchestration::PostgresqlUpgrade).to receive(:call).and_return(true)
        Orchestration::PendingOperations.set('postgresql', :upgrade)
        allow(Orchestration::UpdatePause).to receive(:resume_if_idle!) do
          expect(Orchestration::PendingOperations.get('postgresql')).to be_nil
        end

        described_class.perform_now

        expect(Orchestration::UpdatePause).to have_received(:resume_if_idle!)
      end

      it 'releases it when the upgrade fails' do
        allow(Orchestration::PostgresqlUpgrade).to receive(:call)
          .and_raise(Orchestration::PostgresqlUpgrade::UpgradeError, 'boom')

        described_class.perform_now

        expect(Orchestration::UpdatePause).to have_received(:resume_if_idle!)
      end
    end
  end
end
