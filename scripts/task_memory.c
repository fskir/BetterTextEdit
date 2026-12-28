#include <mach/mach.h>
#include <stdio.h>
#include <stdlib.h>
#include <limits.h>
#include <unistd.h>

// Query only aggregate task counters via a task name port. No debugger rights.
int main(int argc, char **argv) {
    if (argc != 2) {
        fprintf(stderr, "usage: task_memory PID\n");
        return 2;
    }
    char *end;
    long pid = strtol(argv[1], &end, 10);
    if (pid <= 0 || pid > INT_MAX || *end) return 2;
    mach_port_t task = MACH_PORT_NULL;
    kern_return_t result = task_name_for_pid(mach_task_self(), (int)pid, &task);
    if (result != KERN_SUCCESS) {
        fprintf(stderr, "task_name_for_pid: %s\n", mach_error_string(result));
        return 1;
    }
    task_vm_info_data_t vm = {0};
    mach_msg_type_number_t count = TASK_VM_INFO_COUNT;
    result = task_info(task, TASK_VM_INFO, (task_info_t)&vm, &count);
    mach_port_deallocate(mach_task_self(), task);
    if (result != KERN_SUCCESS || count < TASK_VM_INFO_REV1_COUNT) {
        fprintf(stderr, "task_info: %s, count %u\n", mach_error_string(result), count);
        return 1;
    }
    printf("{\"pid\":%ld,\"rss\":%llu,\"peak_rss\":%llu,\"internal\":%llu,"
           "\"external\":%llu,\"device\":%llu,\"reusable\":%llu,\"compressed\":%llu,"
           "\"footprint\":%llu,\"page_size\":%d}\n",
           pid, vm.resident_size, vm.resident_size_peak, vm.internal, vm.external, vm.device,
           vm.reusable, vm.compressed, vm.phys_footprint, vm.page_size);
    return 0;
}
