#include "Core.h"
#include <assert.h>
#include <fcntl.h>
#include <unistd.h>
#include <sys/stat.h>
#include <stdlib.h>
#include <stdio.h>
#include <string.h>
static void file(const char *name,int bytes){
    int fd=open(name,O_CREAT|O_EXCL|O_WRONLY,0600);
    assert(fd>=0);assert(!ftruncate(fd,bytes));assert(!close(fd));
}
int main(void){
    char path[]="/tmp/mikeview-XXXXXX";
    assert(mkdtemp(path));assert(!chdir(path));
    assert(!mkdir("Tool.app",0700));file("Tool.app/part",500);
    assert(!mkdir("Фото 旅行",0700));file("Фото 旅行/Space, тест.HEIC",700);
    file("zero",0);file("film.MOV",1000);assert(!link("film.MOV","copy.MOV"));
    assert(!symlink(".","cycle"));assert(!symlink("missing","dangling"));assert(!mkfifo("pipe",0600));
    Scan s={0};scanTree(&s,path);
    assert(!s.failed&&s.files==5&&s.folders==3&&s.bytes==3200&&s.root->bytes==3200);
    assert(s.skipped==3&&s.counts[SYMBOLIC]==2&&s.counts[SPECIAL]==1);
    for(size_t i=0;i<s.skipped;++i)assert(strstr(s.skips[i].path,path)==s.skips[i].path);
    Node *dir=s.root->child[2],*app=s.root->child[3];assert(app->package);
    char *full=nodePath(dir->child[0]);char expected[512];
    snprintf(expected,sizeof expected,"%s/Фото 旅行/Space, тест.HEIC",path);
    assert(!strcmp(full,expected));free(full);
    assert(classify("a.mov")==VIDEO&&classify("a.HEIC")==PICTURE&&classify("a.flac")==AUDIO);
    assert(classify("a.pages")==DOCUMENT&&classify("x")==OTHER&&classify("a.dmg")==ARCHIVE);
    assert(classify("a.app")==PROGRAM&&classify("x.DYLIB")==COMPONENT&&classify("a.m")==SOURCE);
    assert(classify("swapfile0")==SERVICE&&classify(".DS_Store")==SERVICE);
    Map map={0};
    for(int r=0;r<=3;r++){
        assert(renderMap(&map,s.root,743,440,r,r==1?PROGRAM:-1,true));
        assert(map.used==4&&map.areaCount==1);
        assert(!tileAt(&map,-1,0)&&!tileAt(&map,743,0)&&!tileAt(&map,0,440));
        for(size_t i=0;i<map.used;i++){
            Box b=map.tiles[i].box;
            assert(tileAt(&map,b.x+b.w/2,b.y+b.h/2)==map.tiles+i);
            assert(map.tiles[i].node->bytes);
        }
        for(int y=0;y<440;y++)for(int x=0;x<743;x++){
            Tile *t=tileAt(&map,x,y);if(!t)continue;
            Box b=t->box;assert(x>=b.x&&x<b.x+b.w&&y>=b.y&&y<b.y+b.h);
        }
    }
    assert(renderMap(&map,app,100,100,2,-1,false));
    assert(tileAt(&map,30,30)->node==app->child[0]);
    assert(renderMap(&map,s.root,1,1,2,-1,true));freeMap(&map);freeScan(&s);
    s.cancelled=true;scanTree(&s,path);assert(!s.files);freeScan(&s);
    scanTree(&s,"/this-folder-does-not-exist-MikeView");assert(s.failed&&s.counts[MISSING]==1);freeScan(&s);
    unlink("Tool.app/part");rmdir("Tool.app");unlink("Фото 旅行/Space, тест.HEIC");rmdir("Фото 旅行");
    unlink("film.MOV");unlink("copy.MOV");unlink("zero");unlink("cycle");unlink("dangling");unlink("pipe");
    assert(!chdir("/"));assert(!rmdir(path));
    puts("PASS: file sizes, Unicode paths, application bundles, skips, links, cancellation, colors and all map hit tests");
    return 0;
}
