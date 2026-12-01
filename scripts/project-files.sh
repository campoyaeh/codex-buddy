# Shared by build, test and legacy installation. Paths are relative to the repository.
NATIVE_SOURCES=(Sources/*.m(N))
NATIVE_HEADERS=(Sources/*.h(N))
# Install dependencies before their importers so an existing hook never sees a missing sibling module.
RUNTIME_RESOURCES=(Sources/client_registry.json Sources/state_common.py Sources/providers.py Sources/task_monitor.py Sources/task_bridge.py Sources/integrations.py Sources/update_apply.py)
RUNTIME_NAMES=(${RUNTIME_RESOURCES:t})
