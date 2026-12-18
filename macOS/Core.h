#ifndef MIKEVIEW_CORE_H
#define MIKEVIEW_CORE_H
#include <stdint.h>
#include <stddef.h>
#include <stdbool.h>
#include <stdatomic.h>

enum { VIDEO, PICTURE, AUDIO, DOCUMENT, OTHER, ARCHIVE, PROGRAM, COMPONENT, SOURCE, SERVICE, KINDS };
enum { DENIED, BUSY, MISSING, LONGPATH, DEEP, READERROR, SYMBOLIC, VOLUME, SPECIAL, CLOUD, MIRROR, REASONS };
typedef struct Node Node;
struct Node {
    Node *parent, **child;
    uint64_t bytes;
    unsigned n;
    int kind;                    // -1 for a folder, otherwise a color category
    bool package;
    char name[];
};
typedef struct { char *path; int reason, error; } Skip;
typedef struct {
    Node *root;
    Skip *skips;
    size_t skipped, skipCapacity, counts[REASONS];
    _Atomic uint64_t files, folders, bytes;
    _Atomic bool cancelled;
    int failed;
    uint64_t device, dataDevice;
    bool startup;
} Scan;
typedef struct { int x,y,w,h; } Box;
typedef struct { Node *node; Box box; } Tile;
typedef struct {
    int w,h,filter,relief;
    bool colors,failed;
    uint32_t *pixels, *index;
    Tile *tiles, *areas;
    size_t used, capacity, areaCount, areaCapacity;
} Map;
extern const uint32_t shades[KINDS];
int classify(const char *name);
char *nodePath(const Node *item);
void scanTree(Scan *s,const char *path);
void freeScan(Scan *s);
bool renderMap(Map *m, Node *root,int w,int h,int relief,int filter,bool colors);
void freeMap(Map *m);
Tile *tileAt(Map *m,int x,int y);
#endif
