/// Core message metadata is optional. Never coerce a string or round a number.
int? parseSenderUtcOffsetMinutes(Object? value) =>
    value is int && value >= -840 && value <= 840 && value % 15 == 0
    ? value
    : null;
