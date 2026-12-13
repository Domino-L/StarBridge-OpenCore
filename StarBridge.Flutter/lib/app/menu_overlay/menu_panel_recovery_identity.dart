import 'menu_workspace_controller.dart';
import 'tools/menu_tools.dart';

/// The workspace owns the leases. The dock only exposes registered tools.
Map<String, Object> menuPanelRecoveryIdentities(
  Iterable<MenuPanelLease> leases,
) => {
  for (final lease in leases)
    if (menuToolsById.containsKey(lease.id)) lease.id: lease,
};
