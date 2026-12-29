# The same hazard spec/support/orphaned_services.rb describes: a spec that
# reaches a real `compose up` under the name `solectrus` also reaches the sweep
# that runs before it. The sweep would then force-remove any container of the
# developer's own stack that sits in no network. Specs in spec/integration have
# a project name of their own, for them this is a second line of defense.
#
# Specs that want the sweep itself opt back in with `and_call_original`, and
# scope it to their own project with `stub_const`.
RSpec.configure do |config|
  config.before { allow(Orchestration::DetachedContainers).to receive(:sweep) }
end
