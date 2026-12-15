// Holds a file the way a reader would, until killed: `holder open <file>` keeps a
// descriptor open; `holder map <file>` maps it and closes the descriptor.
#include <fcntl.h>
#include <stdio.h>
#include <string.h>
#include <sys/mman.h>
#include <unistd.h>

int main(int argc, char **argv) {
    if (argc != 3) return 64;
    int fd = open(argv[2], O_RDONLY);
    if (fd < 0) return 1;
    if (strcmp(argv[1], "map") == 0) {
        void *p = mmap(NULL, 4096, PROT_READ, MAP_PRIVATE, fd, 0);
        if (p == MAP_FAILED) return 1;
        close(fd);
    } else if (strcmp(argv[1], "open") != 0) {
        return 64;
    }
    printf("ready\n");
    fflush(stdout);
    for (;;) pause();
}
