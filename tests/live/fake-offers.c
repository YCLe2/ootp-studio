// Test builds only, added to contract.c: offers of mine the probe makes up ("id years aav" a line in OOTP_PROBE_OFFERS), read as the game's own.
#include <sys/stat.h>
#include <stdio.h>
#include <stdlib.h>
static struct { int id; uint8_t offer[0x200]; } fake[32]; static int fakes;
static void fake_read(void) {
    static struct timespec seen; struct stat st; const char *path = getenv("OOTP_PROBE_OFFERS");
    if (!path || stat(path, &st) || !memcmp(&seen, &st.st_mtimespec, sizeof seen)) return;
    seen = st.st_mtimespec; fakes = 0; FILE *f = fopen(path, "r"); int id, years, aav; memset(fake, 0, sizeof fake);
    while (f && fakes < 32 && fscanf(f, "%d %d %d", &id, &years, &aav) == 3) {
        fake[fakes].id = id; fake[fakes].offer[0x74] = (uint8_t)years; for (int k = 0; k < years; k++) memcpy(fake[fakes].offer + 0x38 + 4 * k, &aav, 4); fakes++; }
    if (f) fclose(f);
}
const uint8_t *contract_pending(const uint8_t *p, int own, int league) {
    const uint8_t *o = real_pending(p, own, league); if (o || !p) return o;
    fake_read(); for (int i = 0; i < fakes; i++) if (fake[i].id == rd32(p, P_ID)) return fake[i].offer;
    return NULL;
}
