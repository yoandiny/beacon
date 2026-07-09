
import 'power_button_plugin_platform_interface.dart';

class PowerButtonPlugin {
  Future<String?> getPlatformVersion() {
    return PowerButtonPluginPlatform.instance.getPlatformVersion();
  }
}
