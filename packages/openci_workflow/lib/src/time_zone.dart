enum TimeZone {
  utc('UTC'),

  asiaTokyo('Asia/Tokyo');

  const TimeZone(this.value);

  /// The time zone identifier passed to the `TZ` environment variable.
  final String value;
}
