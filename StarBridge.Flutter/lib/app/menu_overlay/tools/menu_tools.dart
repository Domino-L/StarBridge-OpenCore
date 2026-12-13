import 'hud/hud_tool.dart';
import 'organizations/organizations_tool.dart';
import 'friends/friends_tool.dart';
import 'comms/comms_tool.dart';
import 'rooms/rooms_tool.dart';
import 'screenshot/screenshot_tool.dart';
import 'image/image_tool.dart';
import 'browser/browser_tool.dart';
import 'exec_hangar/exec_hangar_tool.dart';
import 'marketplace/marketplace_tool.dart';
import 'official_fleet/official_fleet_tool.dart';
import 'menu_tool_descriptor.dart';

const menuTools = <MenuToolDescriptor>[
  hudTool,
  organizationsTool,
  friendsTool,
  commsTool,
  roomsTool,
  screenshotTool,
  imageTool,
  browserTool,
  execHangarTool,
  marketplaceTool,
  officialFleetTool,
];

final menuToolsById = Map<String, MenuToolDescriptor>.unmodifiable({
  for (final tool in menuTools) tool.id: tool,
});
