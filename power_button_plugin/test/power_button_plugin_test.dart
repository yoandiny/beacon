import 'package:flutter_test/flutter_test.dart';
import 'package:power_button_plugin/power_button_plugin.dart';
import 'package:power_button_plugin/power_button_plugin_platform_interface.dart';
import 'package:power_button_plugin/power_button_plugin_method_channel.dart';
import 'package:plugin_platform_interface/plugin_platform_interface.dart';

class MockPowerButtonPluginPlatform
    with MockPlatformInterfaceMixin
    implements PowerButtonPluginPlatform {

  @override
  Future<String?> getPlatformVersion() => Future.value('42');
}

void main() {
  final PowerButtonPluginPlatform initialPlatform = PowerButtonPluginPlatform.instance;

  test('$MethodChannelPowerButtonPlugin is the default instance', () {
    expect(initialPlatform, isInstanceOf<MethodChannelPowerButtonPlugin>());
  });

  test('getPlatformVersion', () async {
    PowerButtonPlugin powerButtonPlugin = PowerButtonPlugin();
    MockPowerButtonPluginPlatform fakePlatform = MockPowerButtonPluginPlatform();
    PowerButtonPluginPlatform.instance = fakePlatform;

    expect(await powerButtonPlugin.getPlatformVersion(), '42');
  });
}
