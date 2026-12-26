#include <libgen.h>
#include <limits.h>
#include <mach-o/dyld.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <unistd.h>

int main(int argc, char *argv[]) {
    char raw_path[PATH_MAX];
    uint32_t size = sizeof(raw_path);
    if (_NSGetExecutablePath(raw_path, &size) != 0) {
        fprintf(stderr, "Failed to resolve executable path\n");
        return 1;
    }

    char resolved[PATH_MAX];
    if (!realpath(raw_path, resolved)) {
        strncpy(resolved, raw_path, sizeof(resolved) - 1);
        resolved[sizeof(resolved) - 1] = '\0';
    }

    // resolved = .../ThinkPad T14 Gen 2 Installer.app/Contents/MacOS/ThinkPadT14Installer
    char *macos_dir = dirname(resolved);
    char contents_dir[PATH_MAX];
    snprintf(contents_dir, sizeof(contents_dir), "%s/..", macos_dir);

    char res_dir[PATH_MAX];
    char res_raw[PATH_MAX];
    snprintf(res_raw, sizeof(res_raw), "%s/Resources", contents_dir);
    if (!realpath(res_raw, res_dir)) {
        strncpy(res_dir, res_raw, sizeof(res_dir) - 1);
        res_dir[sizeof(res_dir) - 1] = '\0';
    }

    char js_path[PATH_MAX];
    snprintf(js_path, sizeof(js_path), "%s/t14-gui-installer.js", res_dir);

    // Reenviar --smoke-test u otros flags opcionales si se pasan
    char *exec_argv[16];
    int idx = 0;
    exec_argv[idx++] = "/usr/bin/osascript";
    exec_argv[idx++] = "-l";
    exec_argv[idx++] = "JavaScript";
    exec_argv[idx++] = js_path;
    exec_argv[idx++] = res_dir;
    for (int i = 1; i < argc && idx < 15; i++) {
        // Ignorar -psn_* que macOS LaunchServices pasa al hacer doble clic
        if (strncmp(argv[i], "-psn_", 5) == 0) continue;
        exec_argv[idx++] = argv[i];
    }
    exec_argv[idx] = NULL;

    execv("/usr/bin/osascript", exec_argv);
    perror("execv osascript");
    return 1;
}
