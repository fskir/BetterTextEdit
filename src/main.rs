extern "C" {
    fn ct_app_run() -> std::ffi::c_int;
}

fn main() {
    // Refer to the library to ensure its exported document API is linked.
    std::hint::black_box(cooltextedit::ct_document_new);
    // AppKit runs on the process's main thread.
    std::process::exit(unsafe { ct_app_run() });
}
