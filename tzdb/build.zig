// SPDX-FileCopyrightText: © 2026 Jeffrey C. Ollie <jeff@ocjtech.us>
// SPDX-License-Identifier: MIT

//! Builds the embedded timezone database for this library's own
//! `-Dembed-tzdata`, from the IANA sources this manifest declares.
//!
//! Its own project so that the library's manifest names no timezone data at
//! all; see the comment in `build.zig.zon`. The library's build runs this one
//! with `--prefix` pointing into its cache and compiles what lands there into
//! the `tzdata` module:
//!
//!     zig build install --prefix DIR [-Dtzdata-packing=fat] [-Dtzdata-from=@0]
//!
//! It is also the worked example of what a project depending on the library
//! does to embed the database: declare `tzcode` and `tzdata` in its own
//! manifest and hand the library both directories as options. The library
//! builds zic and packs the result itself.

const std = @import("std");

pub fn build(b: *std.Build) void {
    const packing = b.option(
        []const u8,
        "tzdata-packing",
        "Passed through to the library's option of the same name",
    );
    const from = b.option(
        []const u8,
        "tzdata-from",
        "Passed through to the library's option of the same name",
    );

    const datetime = b.dependency("datetime", .{
        .target = b.graph.host,
        .tzcode = b.dependency("tzcode", .{}).path(""),
        .tzdata = b.dependency("tzdata", .{}).path(""),
        .@"tzdata-packing" = packing,
        .@"tzdata-from" = from,
    });

    b.installDirectory(.{
        .source_dir = datetime.namedLazyPath("tzdata"),
        .install_dir = .prefix,
        .install_subdir = "",
    });
}
