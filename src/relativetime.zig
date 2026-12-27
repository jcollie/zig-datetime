// SPDX-FileCopyrightText: © 2026 Jeffrey C. Ollie <jeff@ocjtech.us>
// SPDX-License-Identifier: MIT

//! How long ago one time was from another, in the one unit a person would
//! pick: "9 hours ago", "last week", "in 3 months".

const std = @import("std");

const DateTime = @import("DateTime.zig");
const Instant = @import("Instant.zig");

/// The distance from one time to another as a count of a single unit.
///
/// `between` works one out and `format` writes it in English. The two are
/// apart so that a caller with its own words, or its own language, can use
/// the count and the unit without the text.
pub const RelativeTime = struct {
    /// How many of `unit`: negative in the past, positive in the future.
    /// Zero, which is only ever seconds, is now.
    count: i64,
    unit: Unit,

    pub const Unit = enum { second, minute, hour, day, week, month, year };

    /// Returns where `then` lies as seen from `now`.
    ///
    /// The unit is the largest of which at least one whole one has passed,
    /// and the count is rounded toward zero, so the answer never claims
    /// more time than there was: 119 minutes is one hour. In order:
    ///
    /// - Under a day, the exact time elapsed is divided into hours, minutes
    ///   or seconds. Under a second is zero seconds.
    /// - From 24 hours on, days are midnights crossed rather than spans of
    ///   24 hours, so that one day is always yesterday's date: 36 hours
    ///   before noon on Wednesday is Tuesday at midnight, one day, and 37
    ///   hours before is Monday, two.
    /// - From seven days, weeks, at seven of those days each.
    /// - From one whole calendar month, months, and from twelve, years. A
    ///   month has passed when the earlier time plus one month, as
    ///   `DateTime.add` adds it, is not after the later one. The 31st of
    ///   January is thus a month before the 28th of February.
    ///
    /// Midnights and months need a calendar, and it is `now`'s: `then` is
    /// first moved to `now`'s offset, whatever its own was. An offset is
    /// not a zone, so where daylight saving changed between the two, `then`
    /// is read an hour away from what the clock showed, and within an hour
    /// of midnight that can move it to the neighboring day.
    pub fn between(then: DateTime, now: DateTime) RelativeTime {
        const from = now.toInstant().timestamp;
        const to = then.toInstant().timestamp;
        const sign: i64 = if (to < from) -1 else 1;

        // The difference of any two DateTimes fits an i64 in seconds, though
        // not in nanoseconds.
        const seconds: i64 = @intCast(@divTrunc(@max(from, to) - @min(from, to), std.time.ns_per_s));

        if (seconds < std.time.s_per_min)
            return .{ .count = sign * seconds, .unit = .second };
        if (seconds < std.time.s_per_hour)
            return .{ .count = sign * @divTrunc(seconds, std.time.s_per_min), .unit = .minute };
        if (seconds < std.time.s_per_day)
            return .{ .count = sign * @divTrunc(seconds, std.time.s_per_hour), .unit = .hour };

        const shift = @as(i128, now.offset) * std.time.ns_per_s;
        const earlier = Instant.fromNanoTimeStamp(@min(from, to) + shift).asDateTime();
        const later = Instant.fromNanoTimeStamp(@max(from, to) + shift).asDateTime();

        const months = wholeMonths(earlier, later);
        if (months >= 12) return .{ .count = sign * @divTrunc(months, 12), .unit = .year };
        if (months >= 1) return .{ .count = sign * months, .unit = .month };

        // At least one, since 24 hours have passed. The exception is the end
        // of the last year a DateTime holds, where both saturate to one date.
        const days = @max(1, @as(i64, later.asDate().toDayNumber()) - earlier.asDate().toDayNumber());
        if (days >= 7) return .{ .count = sign * @divTrunc(days, 7), .unit = .week };
        return .{ .count = sign * days, .unit = .day };
    }

    test between {
        const now: DateTime = .{ .year = 2026, .month = .Dec, .day = 26, .hour = 12 };
        const then: DateTime = .{ .year = 2026, .month = .Dec, .day = 5, .hour = 9 };
        try std.testing.expectEqual(RelativeTime{ .count = -3, .unit = .week }, between(then, now));
        try std.testing.expectEqual(RelativeTime{ .count = 3, .unit = .week }, between(now, then));
    }

    /// Writes this in English, without flushing `writer`.
    ///
    /// A count of one day, week, month or year has a name of its own --
    /// "yesterday" and "tomorrow", "last week" and "next week" -- and zero
    /// is "now". Everything else is the count and the unit, "3 weeks ago"
    /// or "in 3 weeks", hours and below included: "1 hour ago". This is the
    /// `format` that `{f}` calls.
    pub fn format(self: RelativeTime, writer: *std.Io.Writer) std.Io.Writer.Error!void {
        if (self.count == 0) return writer.writeAll("now");

        const past = self.count < 0;
        const count = @abs(self.count);
        const unit = @tagName(self.unit);

        if (count == 1) switch (self.unit) {
            .second, .minute, .hour => {},
            .day => return writer.writeAll(if (past) "yesterday" else "tomorrow"),
            .week, .month, .year => return writer.print("{s} {s}", .{ if (past) "last" else "next", unit }),
        };

        const plural = if (count == 1) "" else "s";
        if (past)
            try writer.print("{d} {s}{s} ago", .{ count, unit, plural })
        else
            try writer.print("in {d} {s}{s}", .{ count, unit, plural });
    }

    test format {
        try std.testing.expectFmt("9 hours ago", "{f}", .{RelativeTime{ .count = -9, .unit = .hour }});
        try std.testing.expectFmt("in 1 minute", "{f}", .{RelativeTime{ .count = 1, .unit = .minute }});
        try std.testing.expectFmt("last week", "{f}", .{RelativeTime{ .count = -1, .unit = .week }});
        try std.testing.expectFmt("tomorrow", "{f}", .{RelativeTime{ .count = 1, .unit = .day }});
        try std.testing.expectFmt("now", "{f}", .{RelativeTime{ .count = 0, .unit = .second }});
    }
};

/// Returns how many whole calendar months lie between two readings of one
/// clock, `earlier` not being after `later`.
///
/// That is the difference between the two months, less one if the last of
/// them is unfinished: if `later` has not yet reached `earlier`'s day and
/// time of day. The day is first clamped to the length of `later`'s month,
/// as `DateTime.add` clamps it.
fn wholeMonths(earlier: DateTime, later: DateTime) i64 {
    const months = (@as(i64, later.year) - earlier.year) * 12 +
        @backingInt(later.month) - @backingInt(earlier.month);

    const day = @min(earlier.day, later.month.lastDay(later.year));
    const unfinished = if (later.day != day)
        later.day < day
    else
        nanosecondOfDay(later) < nanosecondOfDay(earlier);

    return if (unfinished) months - 1 else months;
}

test wholeMonths {
    const jan31: DateTime = .{ .year = 2026, .month = .Jan, .day = 31, .hour = 12 };
    // Clamped to the 28th, and complete only at noon.
    try std.testing.expectEqual(1, wholeMonths(jan31, .{ .year = 2026, .month = .Feb, .day = 28, .hour = 12 }));
    try std.testing.expectEqual(0, wholeMonths(jan31, .{ .year = 2026, .month = .Feb, .day = 28, .hour = 11 }));
    try std.testing.expectEqual(12, wholeMonths(jan31, .{ .year = 2027, .month = .Jan, .day = 31, .hour = 12 }));
}

/// The time of day as nanoseconds since midnight, for comparing two.
fn nanosecondOfDay(at: DateTime) u64 {
    return ((@as(u64, at.hour) * 60 + at.minute) * 60 + at.second) * std.time.ns_per_s + at.nanosecond;
}

test nanosecondOfDay {
    try std.testing.expectEqual(3_661_000_000_005, nanosecondOfDay(.{ .hour = 1, .minute = 1, .second = 1, .nanosecond = 5 }));
}

test "the boundary of every unit, both ways" {
    const at = struct {
        fn at(text: []const u8) !DateTime {
            return (try @import("iso8601.zig").parse(text)).value;
        }
    }.at;

    const cases = [_]struct { then: []const u8, now: []const u8, past: []const u8, future: []const u8 }{
        .{ .then = "2026-12-26T12:00:00Z", .now = "2026-12-26T12:00:00.9Z", .past = "now", .future = "now" },
        .{ .then = "2026-12-26T12:00:00Z", .now = "2026-12-26T12:00:01Z", .past = "1 second ago", .future = "in 1 second" },
        .{ .then = "2026-12-26T12:00:00Z", .now = "2026-12-26T12:00:59Z", .past = "59 seconds ago", .future = "in 59 seconds" },
        .{ .then = "2026-12-26T12:00:00Z", .now = "2026-12-26T12:01:00Z", .past = "1 minute ago", .future = "in 1 minute" },
        .{ .then = "2026-12-26T12:00:00Z", .now = "2026-12-26T12:59:59Z", .past = "59 minutes ago", .future = "in 59 minutes" },
        .{ .then = "2026-12-26T12:00:00Z", .now = "2026-12-26T13:59:59Z", .past = "1 hour ago", .future = "in 1 hour" },
        // Under 24 hours is hours, even across midnight.
        .{ .then = "2026-12-25T12:00:01Z", .now = "2026-12-26T12:00:00Z", .past = "23 hours ago", .future = "in 23 hours" },
        .{ .then = "2026-12-25T12:00:00Z", .now = "2026-12-26T12:00:00Z", .past = "yesterday", .future = "tomorrow" },
        // Days go by the date and not by the hours.
        .{ .then = "2026-12-25T00:00:00Z", .now = "2026-12-26T12:00:00Z", .past = "yesterday", .future = "tomorrow" },
        .{ .then = "2026-12-24T23:59:59Z", .now = "2026-12-26T12:00:00Z", .past = "2 days ago", .future = "in 2 days" },
        .{ .then = "2026-12-20T00:00:00Z", .now = "2026-12-26T12:00:00Z", .past = "6 days ago", .future = "in 6 days" },
        .{ .then = "2026-12-19T23:00:00Z", .now = "2026-12-26T12:00:00Z", .past = "last week", .future = "next week" },
        .{ .then = "2026-12-12T12:00:00Z", .now = "2026-12-26T12:00:00Z", .past = "2 weeks ago", .future = "in 2 weeks" },
        .{ .then = "2026-11-26T12:00:01Z", .now = "2026-12-26T12:00:00Z", .past = "4 weeks ago", .future = "in 4 weeks" },
        .{ .then = "2026-11-26T12:00:00Z", .now = "2026-12-26T12:00:00Z", .past = "last month", .future = "next month" },
        .{ .then = "2026-08-01T12:00:00Z", .now = "2026-12-26T12:00:00Z", .past = "4 months ago", .future = "in 4 months" },
        .{ .then = "2025-12-26T12:00:01Z", .now = "2026-12-26T12:00:00Z", .past = "11 months ago", .future = "in 11 months" },
        .{ .then = "2025-12-26T12:00:00Z", .now = "2026-12-26T12:00:00Z", .past = "last year", .future = "next year" },
        .{ .then = "1956-12-26T12:00:00Z", .now = "2026-12-26T12:00:00Z", .past = "70 years ago", .future = "in 70 years" },
        // A leap day is a year old on the 28th.
        .{ .then = "2024-02-29T12:00:00Z", .now = "2025-02-28T12:00:00Z", .past = "last year", .future = "next year" },
        // The same instant, written against two offsets.
        .{ .then = "2026-12-26T06:00:00-06:00", .now = "2026-12-26T12:00:00Z", .past = "now", .future = "now" },
    };

    for (cases) |case| {
        const then = try at(case.then);
        const now = try at(case.now);
        try std.testing.expectFmt(case.past, "{f}", .{RelativeTime.between(then, now)});
        try std.testing.expectFmt(case.future, "{f}", .{RelativeTime.between(now, then)});
    }
}

test "days are counted on the clock of now" {
    // One pair of instants, 36 and a half hours apart. In UTC and in Chicago
    // two midnights fall between them, and in Tokyo one, where `then` is
    // already the 25th.
    const then: DateTime = .{ .year = 2026, .month = .Dec, .day = 24, .hour = 23 };
    const utc: DateTime = .{ .year = 2026, .month = .Dec, .day = 26, .hour = 11, .minute = 30 };
    const chicago: DateTime = .{ .year = 2026, .month = .Dec, .day = 26, .hour = 5, .minute = 30, .offset = -6 * std.time.s_per_hour };
    try std.testing.expectEqual(utc.toInstant(), chicago.toInstant());

    try std.testing.expectEqual(RelativeTime{ .count = -2, .unit = .day }, RelativeTime.between(then, utc));
    try std.testing.expectEqual(RelativeTime{ .count = -2, .unit = .day }, RelativeTime.between(then, chicago));

    const tokyo: DateTime = .{ .year = 2026, .month = .Dec, .day = 26, .hour = 20, .minute = 30, .offset = 9 * std.time.s_per_hour };
    try std.testing.expectEqual(utc.toInstant(), tokyo.toInstant());
    try std.testing.expectEqual(RelativeTime{ .count = -1, .unit = .day }, RelativeTime.between(then, tokyo));
}
