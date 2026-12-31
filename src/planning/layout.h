#pragma once
enum { TEAM_ACTIVE = 0x2aa0, ACTIVE_MAX = 200, FIELDING = 0xc16, P_ROLE = 0xcb1, P_SERVICE = 0x86c,
       P_HAS_CONTRACT = 0x8d0, P_MINOR_DEAL = 0x8d2, P_CONTRACT_YEARS = 0x93c, P_FA = 0x41,
       LG_FA_YEARS = 0x25a, LG_ARB_YEARS = 0x25c, LG_ID = 0x4e80, LG_LEAST_PAY = 0x278, LG_GAMES = 0x3dc,
       PC_YEARS = 0x74, POS_PLAYABLE = 100,
       P_FA_TYPE = 0xde8, P_HAD_QO = 0x896, P_OPT_OUT = 0x93e,   // FA type (4 = QO comp., 3 = Type A), opt-out after season N
       P_OPT_TYPE = 0x8d6, P_BUYOUT = 0x8e0,   // his contract's options (PLAYER_CONTRACT at +0x8c8): slot 0 the year before last, slot 1 the last; 1 player, 2 team, 3 vesting
       P_POST_OK = 0x8af, P_POST_SET = 0x8b0,  // postseason eligible / list made (TEAM::make_playoff_eligible)
       LG_COMP = 0x2da, LG_QO_VALUE = 0x2c0, LG_QO_ONCE = 0x3a9, LG_OPT_OUTS = 0x394,
       LG_TAX_ON = 0x2de, LG_TAX_PCT = 0x2df, LG_TAX_RATE = 0x2e1,
       LG_WILDCARDS = 0x4e2, LG_SUBS = 0x4b88, LG_NSUBS = 0x4b94, SUB_DIVS = 0x40, SUB_NDIVS = 0x4c, DIV_TEAMS = 0x20,
       TS_WINS = 0x882, TS_LOSSES = 0x884, TS_SCORED = 0x64, TS_ALLOWED = 0x1bc,
       P_DRAFT_YEAR = 0xdc0, P_DRAFT_ROUND = 0xde2,   // draft year: 16-bit (sort_player_by_draft_year)
       MAX_ROUND = 60 };   // tax line: % of the league's average payroll
