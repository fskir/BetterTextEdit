// Private to the Rust allocator. These mappings are anonymous, never file-backed.
#include <errno.h>
#include <mach/mach.h>
#include <mach/mach_vm.h>
#include <os/log.h>
#include <stdbool.h>
#include <stddef.h>
#include <sys/mman.h>

void *ct_map_buffer(size_t size) {
    void *result = mmap(NULL, size, PROT_READ | PROT_WRITE, MAP_PRIVATE | MAP_ANON, -1, 0);
    return result == MAP_FAILED ? NULL : result;
}

void ct_unmap_buffer(void *buffer, size_t size) {
    if (munmap(buffer, size) != 0)
        os_log_fault(OS_LOG_DEFAULT, "BetterTextEdit: unable to unmap a Rust buffer (%d)", errno);
}

// Both regions belong to this process and are page-aligned. Use ordinary
// pointer copies for partial pages, crossing the threshold or a VM copy error.
bool ct_copy_pages(void *dst, const void *src, size_t size) {
    return size % vm_page_size == 0 &&
        mach_vm_copy(mach_task_self(), (mach_vm_address_t)src, size, (mach_vm_address_t)dst) == KERN_SUCCESS;
}
