// Load a release dylib into a standalone test process. No game or Steam startup.
#include <dlfcn.h>
#include <stdio.h>
int main(int argc,char **argv) {
    if (argc!=2) return 2;
    void *engine=dlopen(argv[1],RTLD_LOCAL|RTLD_NOW);
    if (!engine) { fprintf(stderr,"%s\n",dlerror()); return 3; }
    const char *names[]={"league_names_self_test","growth_self_test","atbat_self_test",
        "roles_self_test","trade_policy_self_test","record_self_test",
        "stove_model_self_test","rosterplan_self_test","tabutil_self_test"};
    int failures=0;
    for (unsigned i=0;i<sizeof names/sizeof names[0];i++) {
        const char *(*test)(void)=(void *)dlsym(engine,names[i]);
        const char *error=test ? test() : dlerror();
        printf("%s %s %s\n",error ? "FAIL":"PASS",names[i],error ? error:"");
        failures+=error!=NULL;
    }
    return failures!=0;
}
