#ifndef BP_LIBPROC_COMPAT_H
#define BP_LIBPROC_COMPAT_H

#include <stdint.h>
#include <sys/types.h>
#include <sys/resource.h>
#include <dlfcn.h>

#ifndef PROC_PIDPATHINFO_MAXSIZE
#define PROC_PIDPATHINFO_MAXSIZE (4 * 1024)
#endif

// Fallback definitions if an SDK omits rusage_info_v4 in <sys/resource.h>
#ifndef RUSAGE_INFO_V4
#define RUSAGE_INFO_V4 4
typedef void *rusage_info_t;

struct rusage_info_v4 {
    uint8_t  ri_uuid[16];
    uint64_t ri_user_time;
    uint64_t ri_system_time;
    uint64_t ri_pkg_idle_wkups;
    uint64_t ri_interrupt_wkups;
    uint64_t ri_pageins;
    uint64_t ri_wired_size;
    uint64_t ri_resident_size;
    uint64_t ri_phys_footprint;
    uint64_t ri_proc_start_abstime;
    uint64_t ri_proc_exit_abstime;
    uint64_t ri_child_user_time;
    uint64_t ri_child_system_time;
    uint64_t ri_child_pkg_idle_wkups;
    uint64_t ri_child_interrupt_wkups;
    uint64_t ri_child_pageins;
    uint64_t ri_child_elapsed_abstime;
    uint64_t ri_diskio_bytesread;
    uint64_t ri_diskio_byteswritten;
    uint64_t ri_cpu_time_qos_default;
    uint64_t ri_cpu_time_qos_maintenance;
    uint64_t ri_cpu_time_qos_background;
    uint64_t ri_cpu_time_qos_utility;
    uint64_t ri_cpu_time_qos_legacy;
    uint64_t ri_cpu_time_qos_user_initiated;
    uint64_t ri_cpu_time_qos_user_interactive;
    uint64_t ri_billed_system_time;
    uint64_t ri_serviced_system_time;
    uint64_t ri_logical_writes;
    uint64_t ri_lifetime_max_phys_footprint;
    uint64_t ri_instructions;
    uint64_t ri_cycles;
    uint64_t ri_billed_energy;
    uint64_t ri_serviced_energy;
    uint64_t ri_interval_max_phys_footprint;
    uint64_t ri_runnable_time;
};
#endif

typedef int (*bp_proc_pidpath_fn)(int pid, void *buffer, uint32_t buffersize);
typedef int (*bp_proc_pid_rusage_fn)(int pid, int flavor, rusage_info_t *buffer);

static inline bp_proc_pidpath_fn bp_resolve_proc_pidpath(void) {
    static bp_proc_pidpath_fn fn = NULL;
    static int resolved = 0;
    if (!resolved) {
        fn = (bp_proc_pidpath_fn)dlsym(RTLD_DEFAULT, "proc_pidpath");
        resolved = 1;
    }
    return fn;
}

static inline bp_proc_pid_rusage_fn bp_resolve_proc_pid_rusage(void) {
    static bp_proc_pid_rusage_fn fn = NULL;
    static int resolved = 0;
    if (!resolved) {
        fn = (bp_proc_pid_rusage_fn)dlsym(RTLD_DEFAULT, "proc_pid_rusage");
        resolved = 1;
    }
    return fn;
}

#endif /* BP_LIBPROC_COMPAT_H */
