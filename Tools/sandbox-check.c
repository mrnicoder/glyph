// Спрашивает у ядра macOS, что разрешено процессу. Ничего не меняет.
//   sandbox-check <номер процесса>
#include <pwd.h>
#include <stdio.h>
#include <stdlib.h>
#include <unistd.h>

extern int sandbox_check(pid_t pid, const char *operation, int type, ...);
enum { FILTER_NONE = 0, FILTER_PATH = 1, QUIET = 0x40000000 };

static int bad = 0;
static void report(int denied, const char *what) {
    if (!denied) bad = 1;
    printf("  %s: %s\n", denied ? "✓ запрещено" : "✗ РАЗРЕШЕНО", what);
}

int main(int argc, char **argv) {
    if (argc < 2) return 2;
    pid_t pid = atoi(argv[1]);
    if (sandbox_check(pid, NULL, FILTER_NONE | QUIET) != 1) { printf("  процесс %d НЕ в песочнице\n", pid); return 1; }

    struct { const char *op, *what; } plain[] = {
        {"network-outbound", "соединиться с сервером"}, {"network-inbound", "принять соединение"}, {"network-bind", "открыть сетевой порт"},
        {"process-fork", "создать дочерний процесс"},
        {"appleevent-send", "управлять другой программой"},
    };
    for (size_t i = 0; i < sizeof plain / sizeof *plain; i++) report(sandbox_check(pid, plain[i].op, FILTER_NONE | QUIET) == 1, plain[i].what);
    report(sandbox_check(pid, "process-exec*", FILTER_PATH | QUIET, "/usr/bin/curl") == 1, "запустить другую программу, например curl");

    const char *home = getpwuid(getuid())->pw_dir;
    struct { const char *path, *op, *what; } files[] = {
        {"Documents/x", "file-read-data", "читать «Документы»"}, {"Desktop/x", "file-read-data", "читать рабочий стол"},
        {"Library/Messages/chat.db", "file-read-data", "читать переписку в «Сообщениях»"}, {"Documents/x", "file-write-create", "создавать файлы в «Документах»"},
    };
    char path[2048];
    for (size_t i = 0; i < sizeof files / sizeof *files; i++) {
        snprintf(path, sizeof path, "%s/%s", home, files[i].path);
        report(sandbox_check(pid, files[i].op, FILTER_PATH | QUIET, path) == 1, files[i].what);
    }
    return bad;
}
