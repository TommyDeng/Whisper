import 'package:flutter_test/flutter_test.dart';
import 'package:whisper/call/call_audio.dart';
import 'package:whisper/call/call_devices.dart';

const _mic = AudioDeviceOption(deviceId: 'mic', label: '麦克风', kind: 'audioinput');
const _otherMic = AudioDeviceOption(deviceId: 'mic-2', label: '摄像头', kind: 'audioinput');
const _speaker = AudioDeviceOption(deviceId: 'spk', label: '扬声器');
const _monitor = AudioDeviceOption(deviceId: 'hdmi', label: '显示器音频');

void main() {
  late List<AudioDeviceOption> options;
  late SystemAudioDefaults defaults;
  late int enumerations;
  late List<String> selected;

  CallDevices devices({bool fallbackToFirst = false}) => CallDevices(
    enumerate: () async {
      enumerations++;
      return options;
    },
    systemDefaults: () async => defaults,
    selectInput: (id) async => selected.add('in:$id'),
    selectOutput: (id) async => selected.add('out:$id'),
    fallbackToFirst: fallbackToFirst,
  );

  setUp(() {
    options = const [_monitor, _speaker, _otherMic, _mic];
    defaults = (output: 'SPK', input: 'MIC');
    enumerations = 0;
    selected = [];
  });

  test('打开麦克风到开始播放只枚举一次，按系统默认选', () async {
    final subject = devices();
    await subject.prepare();
    // 插件只认 optional 里的 sourceId，写在外层会用成枚举到的第一个麦克风
    expect(subject.constraints, {
      'optional': [
        {'sourceId': 'mic'},
      ],
      'deviceId': 'spk',
    });
    expect(subject.outputLabel, '扬声器');

    await subject.confirmInput();
    await subject.confirmOutput();
    expect(enumerations, 1);
    expect(selected, ['out:spk']);
  });

  test('等接听时换了默认扬声器：重新枚举，送到新的那个', () async {
    final subject = devices();
    await subject.prepare();
    defaults = (output: 'hdmi', input: 'mic');
    await subject.confirmOutput();

    expect(enumerations, 2);
    expect(selected, ['out:hdmi']);
    expect(subject.outputLabel, '显示器音频');
  });

  test('一开始什么都枚举不到：麦克风打开后再枚举一次并选回来', () async {
    final all = options;
    options = const [];
    final subject = devices();
    await subject.prepare();
    expect(subject.constraints, isEmpty);

    options = all;
    await subject.confirmInput();
    await subject.confirmOutput();
    expect(enumerations, 2);
    expect(selected, ['in:mic', 'out:spk']);
  });

  test('找不到系统默认设备：不指定，也不取第一个', () async {
    defaults = (output: null, input: null);
    final subject = devices();
    await subject.prepare();
    await subject.confirmOutput();
    expect(subject.constraints, isEmpty);
    expect(selected, isEmpty);
    expect(subject.outputLabel, '系统默认');
  });
}
