/// 聊天里的时间：怎么写、哪条消息上面要出时间行。
///
/// 都是纯函数。“今天”“昨天”只比日历上的年月日，不比相差多少小时：
/// 夏令时切换的那天不是 24 小时。
library;

/// 和上一条隔了这么久，就重新标一次时间。
const Duration kTimeLineGap = Duration(minutes: 5);

const _weekdays = ['一', '二', '三', '四', '五', '六', '日'];

/// 两个时间隔几个日历日；[to] 更晚时为正。
int calendarDaysBetween(DateTime from, DateTime to) => DateTime.utc(
  to.year,
  to.month,
  to.day,
).difference(DateTime.utc(from.year, from.month, from.day)).inDays;

/// `14:32`，24 小时制。
String formatClock(DateTime time) =>
    '${'${time.hour}'.padLeft(2, '0')}:${'${time.minute}'.padLeft(2, '0')}';

/// 时间行的写法，[now] 是现在。比今天晚的（对方时钟不准）写日期，不写“明天”。
String formatTimeLine(DateTime time, DateTime now) {
  final clock = formatClock(time);
  final date = '${time.month}月${time.day}日 $clock';
  return switch (calendarDaysBetween(time, now)) {
    0 => clock,
    1 => '昨天 $clock',
    >= 2 && <= 6 => '星期${_weekdays[time.weekday - 1]} $clock',
    _ => time.year == now.year ? date : '${time.year}年$date',
  };
}

/// [time] 这条消息上面要不要时间行；[previous] 是上一条的时间，第一条没有。
bool needsTimeLine(DateTime? previous, DateTime time) =>
    previous == null ||
    calendarDaysBetween(previous, time) != 0 ||
    time.difference(previous) >= kTimeLineGap;

/// 离 [now] 之后最近的零点还有多久。
Duration untilMidnight(DateTime now) =>
    DateTime(now.year, now.month, now.day + 1).difference(now);
