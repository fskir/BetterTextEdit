use std::{env, path::PathBuf, process::Command};

fn run(command: &mut Command) {
    let status = command.status().expect("could not start native build tool");
    assert!(status.success(), "native build failed: {command:?}");
}

fn main() {
    let output = PathBuf::from(env::var_os("OUT_DIR").unwrap());
    let sources = [
        "native/App.m",
        "native/Editor.m",
        "native/TextEncoding.m",
        "native/Metadata.m",
        "native/LargeBuffers.c",
    ];
    let mut objects = Vec::new();
    for source in sources {
        println!("cargo:rerun-if-changed={source}");
        let object = output
            .join(PathBuf::from(source).file_stem().unwrap())
            .with_extension("o");
        run(Command::new("xcrun")
            .args([
                "clang",
                "-fobjc-arc",
                "-fblocks",
                "-O2",
                "-Wall",
                "-Wextra",
                "-Wno-unused-parameter",
                "-Wno-deprecated-declarations",
                "-arch",
                "arm64",
                "-mmacosx-version-min=26.0",
                "-Iinclude",
                "-Inative",
                "-c",
                source,
                "-o",
            ])
            .arg(&object));
        objects.push(object);
    }
    let archive = output.join("libcooltext_native.a");
    run(Command::new("xcrun")
        .args(["ar", "crs"])
        .arg(&archive)
        .args(&objects));
    for header in [
        "include/core.h",
        "native/FileOpening.inc",
        "native/LongLine.inc",
        "native/Editor.h",
        "native/Utilities.inc",
        "native/Diff.inc",
        "native/History.inc",
        "native/Search.inc",
        "native/SearchEditor.inc",
        "native/Integration.inc",
        "native/Onboarding.inc",
        "native/Tour.inc",
        "native/Export.inc",
        "native/Session.inc",
        "native/Status.inc",
        "native/Markdown.inc",
        "native/Tables.inc",
        "native/TextEncoding.h",
        "native/Metadata.h",
        "native/Localization.h",
    ] {
        println!("cargo:rerun-if-changed={header}");
    }
    println!("cargo:rustc-link-search=native={}", output.display());
    println!("cargo:rustc-link-lib=static=cooltext_native");
    for framework in [
        "AppKit",
        "QuartzCore",
        "Foundation",
        "UniformTypeIdentifiers",
    ] {
        println!("cargo:rustc-link-lib=framework={framework}");
    }
}
