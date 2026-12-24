/// 一通通话用哪个麦克风、哪个扬声器。
///
/// 枚举设备要在平台线程上逐个问声卡，慢的机器上要几百毫秒，所以打开麦克风时只枚举一次，
/// 选好的结果留着用。设备的操作都由调用方传进来，方便单测。
library;

import 'call_audio.dart';

/// 系统当前的默认输出 / 输入设备 id；拿不到的为 null。
typedef SystemAudioDefaults = ({String? output, String? input});

class CallDevices {
  CallDevices({
    required this.enumerate,
    required this.systemDefaults,
    required this.selectInput,
    required this.selectOutput,
    required this.fallbackToFirst,
  });

  final Future<List<AudioDeviceOption>> Function() enumerate;
  final Future<SystemAudioDefaults> Function() systemDefaults;
  final Future<void> Function(String id) selectInput;
  final Future<void> Function(String id) selectOutput;

  /// 找不到默认设备时要不要取第一个。Windows 上不取：第一个常常是显示器之类的设备，
  /// 声音会被送到用户没在听的地方，宁可不指定。
  final bool fallbackToFirst;

  SystemAudioDefaults _defaults = (output: null, input: null);
  bool _found = false;
  String? _inputId;
  String? _outputId;
  String? _outputLabel;

  /// 选中的播放设备名，显示在通话诊断里；还没选过时为 null。
  String? get outputLabel => _outputLabel;

  /// 打开麦克风之前调用：枚举一次并选好。失败就走系统默认。
  Future<void> prepare() async {
    try {
      await _load();
    } catch (_) {
      // 枚举失败时不指定设备
    }
  }

  /// 打开麦克风的参数里指定设备的那几项。
  ///
  /// flutter_webrtc 1.6.3 桌面端：麦克风只认 `optional` 里的 `sourceId`，直接写在外层
  /// 不认，会用枚举到的第一个；扬声器认外层的 `deviceId`。
  Map<String, dynamic> get constraints => {
    if (_inputId != null)
      'optional': [
        {'sourceId': _inputId},
      ],
    'deviceId': ?_outputId,
  };

  /// 麦克风打开之后调用。声卡模块刚启动时可能什么都枚举不到，这时才再枚举一次、
  /// 把设备选回来；平时已经由 [constraints] 选好，不用再选。
  Future<void> confirmInput() async {
    if (_found) return;
    try {
      await _load();
      final input = _inputId;
      if (input != null) await selectInput(input);
    } catch (_) {
      // 平台不支持或枚举为空时保持系统默认
    }
  }

  /// 对方的声音要开始播放时调用。
  ///
  /// 呼出后等对方接听可能要几十秒，这期间用户可能插上耳机、换了默认设备，所以再问一次
  /// 系统默认是谁：没变就沿用选好的，变了才重新枚举。
  Future<void> confirmOutput() async {
    try {
      if (!_found || (await systemDefaults()).output != _defaults.output) {
        await _load();
      }
      final output = _outputId;
      if (output != null) await selectOutput(output);
    } catch (_) {
      // 本机或平台不支持选择输出设备时保持系统默认
    }
  }

  Future<void> _load() async {
    final options = await enumerate();
    _defaults = await systemDefaults();
    _found = options.any(
      (option) => option.kind == 'audioinput' || option.kind == 'audiooutput',
    );
    _inputId = pickDefaultRecordingDeviceId(
      options,
      systemDefaultId: _defaults.input,
      fallbackToFirst: fallbackToFirst,
    );
    _outputId = pickDefaultPlayoutDeviceId(
      options,
      systemDefaultId: _defaults.output,
      fallbackToFirst: fallbackToFirst,
    );
    _outputLabel = _outputId == null
        ? '系统默认'
        : deviceLabelFor(options, _outputId);
  }
}
