//! Large transient parser allocations otherwise remain dirty in empty large
//! malloc regions after every reparse. Keep all small/over-aligned allocations
//! on System. The two paths are distinguished solely by Layout, even at free.
use std::alloc::{GlobalAlloc, Layout, System};
use std::ptr;

extern "C" {
    fn ct_copy_pages(dst: *mut u8, src: *const u8, n: usize) -> bool;
    fn ct_map_buffer(size: usize) -> *mut u8;
    fn ct_unmap_buffer(buffer: *mut u8, size: usize);
}

struct MacBuffers;
#[global_allocator]
static ALLOCATOR: MacBuffers = MacBuffers;

const LARGE: usize = 4 * 1024 * 1024;
fn mapped(layout: Layout) -> bool {
    layout.size() >= LARGE && layout.align() <= 4096
}

// SAFETY: An anonymous mapping is zeroed and at least 4096-byte aligned on
// macOS. Neither backend allocates through Rust. The original size/alignment
// determine the matching deallocator; failure always leaves the old block live.
unsafe impl GlobalAlloc for MacBuffers {
    unsafe fn alloc(&self, layout: Layout) -> *mut u8 {
        if mapped(layout) {
            ct_map_buffer(layout.size())
        } else {
            System.alloc(layout)
        }
    }
    unsafe fn alloc_zeroed(&self, layout: Layout) -> *mut u8 {
        if mapped(layout) {
            ct_map_buffer(layout.size())
        } else {
            System.alloc_zeroed(layout)
        }
    }
    unsafe fn dealloc(&self, p: *mut u8, layout: Layout) {
        if mapped(layout) {
            ct_unmap_buffer(p, layout.size());
        } else {
            System.dealloc(p, layout);
        }
    }
    unsafe fn realloc(&self, p: *mut u8, old: Layout, size: usize) -> *mut u8 {
        // A valid nonzero size with the same alignment is a GlobalAlloc precondition.
        let new = Layout::from_size_align_unchecked(size, old.align());
        if !mapped(old) && !mapped(new) {
            return System.realloc(p, old, size);
        }
        let next = self.alloc(new);
        if !next.is_null() {
            let bytes = old.size().min(size);
            if !mapped(old) || !mapped(new) || !ct_copy_pages(next, p, bytes) {
                ptr::copy_nonoverlapping(p, next, bytes);
            }
            self.dealloc(p, old);
        }
        next
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use std::slice;

    #[test]
    fn resize_across_mapping_boundary() {
        // Exercise both allocation paths directly, including an over-aligned
        // System allocation and non-page-sized partial copies.
        for align in [1, 4096, 32768] {
            let mut layout = Layout::from_size_align(LARGE - 1, align).unwrap();
            // SAFETY: Each successful allocation is initialized before reading.
            // Realloc consumes only its original pointer and exact prior Layout.
            unsafe {
                let mut p = ALLOCATOR.alloc_zeroed(layout);
                assert!(!p.is_null());
                assert!(slice::from_raw_parts(p, layout.size())
                    .iter()
                    .all(|&b| b == 0));
                for size in [LARGE, LARGE * 2, LARGE + 1, LARGE - 1, 257] {
                    let before = layout.size();
                    slice::from_raw_parts_mut(p, before).fill(0xa6);
                    p = ALLOCATOR.realloc(p, layout, size);
                    assert!(!p.is_null());
                    assert_eq!(p as usize % align, 0);
                    assert!(slice::from_raw_parts(p, before.min(size))
                        .iter()
                        .all(|&b| b == 0xa6));
                    layout = Layout::from_size_align(size, align).unwrap();
                }
                ALLOCATOR.dealloc(p, layout);
            }
        }
    }

    #[test]
    fn fresh_mapping_is_zeroed_and_owned() {
        let layout = Layout::from_size_align(LARGE + 16385, 16).unwrap();
        // SAFETY: alloc_zeroed initializes exactly the requested buffer.
        unsafe {
            let p = ALLOCATOR.alloc_zeroed(layout);
            assert!(!p.is_null());
            assert!(slice::from_raw_parts(p, layout.size())
                .iter()
                .all(|&b| b == 0));
            ALLOCATOR.dealloc(p, layout);
        }
    }
}
