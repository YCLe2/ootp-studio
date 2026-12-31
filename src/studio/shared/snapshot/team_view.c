#include "studio/shared/snapshot/team_view.h"

#include <CoreFoundation/CoreFoundation.h>
#include <string.h>

void studio_team_view_clear(StudioTeamView *view)
{
    view->snapshot = 0;
    view->team_name[0] = view->league_name[0] = '\0';
    view->roster = (StudioReadonlyReply){0};
    memset(view->selected, 0, sizeof view->selected);
    view->selected_count = 0;
}

static StudioTeamViewChange drop(StudioTeamView *view, StudioTeamViewChange change,
                                 StudioReadonlyCode code)
{
    studio_team_view_clear(view);
    view->code = code;
    return change;
}

static StudioTeamViewChange compare(const StudioReadonlyIdentity *a,
                                    const StudioReadonlyIdentity *b)
{
    if (a->generation != b->generation)
        return STUDIO_TEAM_VIEW_SAVE_CHANGED;
    if (a->team_id != b->team_id || a->organization_id != b->organization_id)
        return STUDIO_TEAM_VIEW_TEAM_CHANGED;
    return a->date == b->date ? STUDIO_TEAM_VIEW_SAME : STUDIO_TEAM_VIEW_DATE_CHANGED;
}

static const void *find_player(const StudioReadonlyReply *roster, int32_t player_id,
                               uint32_t *birth_date)
{
    for (uint32_t i = 0; i < roster->count; i++)
        if (roster->players[i].player_id == player_id) {
            *birth_date = roster->players[i].birth_date;
            return &roster->players[i];
        }
    return NULL;
}

static bool same_roster(const StudioReadonlyReply *a, const StudioReadonlyReply *b)
{
    /* Rows have no padding, and the client zeroes what follows a name. */
    return a->count == b->count && a->truncated == b->truncated &&
           memcmp(a->players, b->players, a->count * sizeof a->players[0]) == 0;
}

/* Which of the two an ID means cannot be known, so no such roster is used. */
static bool has_duplicate(const StudioReadonlyReply *roster)
{
    for (uint32_t i = 1; i < roster->count; i++)
        for (uint32_t k = 0; k < i; k++)
            if (roster->players[i].player_id == roster->players[k].player_id)
                return true;
    return false;
}

/* An ID with another birth date is another player. */
static bool keep_selection(StudioTeamView *view, const StudioReadonlyReply *next)
{
    size_t kept = 0;
    for (size_t i = 0; i < view->selected_count; i++) {
        const int32_t id = view->selected[i];
        uint32_t before = 0, after = 0;
        if (find_player(&view->roster, id, &before) != NULL &&
            find_player(next, id, &after) != NULL && before == after)
            view->selected[kept++] = id;
    }
    const bool all = kept == view->selected_count;
    for (size_t i = kept; i < STUDIO_TEAM_VIEW_MAX_SELECTED; i++)
        view->selected[i] = 0;
    view->selected_count = kept;
    return all;
}

StudioTeamViewChange studio_team_view_refresh(StudioTeamView *view,
                                              StudioTeamViewAsk ask, void *user)
{
    StudioReadonlyRequest request = {.command = STUDIO_READONLY_STATUS};
    StudioReadonlyReply reply;
    StudioTeamViewChange change = STUDIO_TEAM_VIEW_LOADED;

    if (!ask(user, &request, &reply))
        return drop(view, STUDIO_TEAM_VIEW_DISCONNECTED, STUDIO_READONLY_NO_REPLY);
    if (reply.code != STUDIO_READONLY_OK)
        return drop(view, STUDIO_TEAM_VIEW_REFUSED, reply.code);
    if (view->snapshot != 0) {
        change = compare(&view->roster.identity, &reply.identity);
        /* On another date the old roster still says who was selected. */
        if (change != STUDIO_TEAM_VIEW_SAME && change != STUDIO_TEAM_VIEW_DATE_CHANGED)
            studio_team_view_clear(view);
    }
    char team_name[STUDIO_READONLY_NAME_SIZE], league_name[STUDIO_READONLY_NAME_SIZE];
    memcpy(team_name, reply.team_name, sizeof team_name);
    memcpy(league_name, reply.league_name, sizeof league_name);
    request = (StudioReadonlyRequest){.command = STUDIO_READONLY_ROSTER,
        .identity = reply.identity, .limit = STUDIO_READONLY_MAX_ROWS};
    if (!ask(user, &request, &reply))
        return drop(view, STUDIO_TEAM_VIEW_DISCONNECTED, STUDIO_READONLY_NO_REPLY);
    if (reply.code != STUDIO_READONLY_OK)
        return drop(view, STUDIO_TEAM_VIEW_REFUSED, reply.code);
    if (compare(&request.identity, &reply.identity) != STUDIO_TEAM_VIEW_SAME)
        return drop(view, STUDIO_TEAM_VIEW_REFUSED, STUDIO_READONLY_STALE);
    if (has_duplicate(&reply))
        return drop(view, STUDIO_TEAM_VIEW_UNRELIABLE, STUDIO_READONLY_OK);

    view->code = STUDIO_READONLY_OK;
    memcpy(view->team_name, team_name, sizeof team_name);
    memcpy(view->league_name, league_name, sizeof league_name);
    if (view->snapshot != 0 && change == STUDIO_TEAM_VIEW_SAME &&
        same_roster(&view->roster, &reply))
        return STUDIO_TEAM_VIEW_SAME;
    if (!keep_selection(view, &reply))
        change = STUDIO_TEAM_VIEW_PLAYERS_CHANGED;
    view->roster = reply;
    view->snapshot = ++view->last_snapshot;
    return change;
}

/* Names come as "First Last"; East Asian ones are also typed as LastFirst. */
static void swap_name(const char *name, char out[STUDIO_READONLY_NAME_SIZE])
{
    const char *space = strrchr(name, ' ');
    out[0] = '\0';
    if (space == NULL)
        return;
    strlcpy(out, space + 1, STUDIO_READONLY_NAME_SIZE);
    const size_t last = strlen(out);
    memcpy(out + last, name, (size_t)(space - name));
    out[last + (size_t)(space - name)] = '\0';
}

static bool contains(const char *text, CFStringRef word)
{
    CFStringRef string =
        CFStringCreateWithCString(NULL, text, kCFStringEncodingUTF8);
    if (string == NULL)
        return false;
    const bool found =
        CFStringFindWithOptions(string, word, CFRangeMake(0, CFStringGetLength(string)),
                                kCFCompareCaseInsensitive | kCFCompareNonliteral |
                                    kCFCompareDiacriticInsensitive |
                                    kCFCompareWidthInsensitive,
                                NULL);
    CFRelease(string);
    return found;
}

static bool is_id(CFStringRef word, int32_t player_id)
{
    CFStringRef id = CFStringCreateWithFormat(NULL, NULL, CFSTR("%d"), (int)player_id);
    const bool same = id != NULL && CFEqual(id, word);
    if (id != NULL)
        CFRelease(id);
    return same;
}

/* The words of the query, or NULL if it is not UTF-8. */
static CFMutableArrayRef split(const char *query)
{
    CFMutableArrayRef words = NULL;
    CFArrayRef parts = NULL;
    CFMutableStringRef text = NULL;
    CFStringRef string =
        query == NULL ? NULL
                      : CFStringCreateWithCString(NULL, query, kCFStringEncodingUTF8);
    if (string != NULL)
        text = CFStringCreateMutableCopy(NULL, 0, string);
    if (text != NULL) {
        static const UniChar spaces[] = {'\t', '\n', '\r', 0xa0, 0x3000};
        for (size_t i = 0; i < sizeof spaces / sizeof spaces[0]; i++) {
            CFStringRef space = CFStringCreateWithCharacters(NULL, &spaces[i], 1);
            if (space == NULL)
                continue;
            CFStringFindAndReplace(text, space, CFSTR(" "),
                                   CFRangeMake(0, CFStringGetLength(text)), 0);
            CFRelease(space);
        }
        parts = CFStringCreateArrayBySeparatingStrings(NULL, text, CFSTR(" "));
    }
    if (parts != NULL)
        words = CFArrayCreateMutable(NULL, 0, &kCFTypeArrayCallBacks);
    for (CFIndex i = 0; words != NULL && i < CFArrayGetCount(parts); i++) {
        CFStringRef part = CFArrayGetValueAtIndex(parts, i);
        if (CFStringGetLength(part) > 0)
            CFArrayAppendValue(words, part);
    }
    if (parts != NULL)
        CFRelease(parts);
    if (text != NULL)
        CFRelease(text);
    if (string != NULL)
        CFRelease(string);
    return words;
}

size_t studio_team_view_search(const StudioTeamView *view, const char *query,
                               uint32_t *positions, size_t max)
{
    size_t found = 0;
    CFMutableArrayRef words = split(query);
    if (words == NULL)
        return 0;
    for (uint32_t i = 0; i < view->roster.count; i++) {
        char swapped[STUDIO_READONLY_NAME_SIZE];
        bool match = true;
        swap_name(view->roster.players[i].name, swapped);
        for (CFIndex k = 0; match && k < CFArrayGetCount(words); k++) {
            CFStringRef word = CFArrayGetValueAtIndex(words, k);
            match = contains(view->roster.players[i].name, word) ||
                    contains(swapped, word) ||
                    contains(view->roster.players[i].original_name, word) ||
                    is_id(word, view->roster.players[i].player_id);
        }
        if (match && found++ < max)
            positions[found - 1] = i;
    }
    CFRelease(words);
    return found;
}

bool studio_team_view_select(StudioTeamView *view, int32_t player_id)
{
    uint32_t birth_date;
    if (find_player(&view->roster, player_id, &birth_date) == NULL)
        return false;
    for (size_t i = 0; i < view->selected_count; i++)
        if (view->selected[i] == player_id)
            return true;
    if (view->selected_count == STUDIO_TEAM_VIEW_MAX_SELECTED)
        return false;
    view->selected[view->selected_count++] = player_id;
    return true;
}

void studio_team_view_deselect(StudioTeamView *view, int32_t player_id)
{
    size_t kept = 0;
    for (size_t i = 0; i < view->selected_count; i++)
        if (view->selected[i] != player_id)
            view->selected[kept++] = view->selected[i];
    for (size_t i = kept; i < STUDIO_TEAM_VIEW_MAX_SELECTED; i++)
        view->selected[i] = 0;
    view->selected_count = kept;
}
