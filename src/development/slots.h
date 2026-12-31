#pragma once
enum { F_PITCH = 0x10b4, F_MOVE = 0x10e4, F_CTRL = 0x10e8, F_STAM = 0x10ec, F_BABIP = 0x10f0, F_GAP = 0x10f4,
       F_POW = 0x10f8, F_AVK = 0x10fc, F_EYE = 0x1100, F_SPD = 0x1104, F_DEF = 0x1108, FOCUS_LOCKED = 0xdfc,
       PITCH_CUR = 0xb86, PITCH_POT = 0xbb6, NPITCH = 12, SL_MAX = 100, SL_MID = 50 };

typedef struct { int slot, cur, pot; } Slot;
static const Slot bat_slots[] = { { F_BABIP, 0xa8e, 0xac6 }, { F_GAP, 0xa88, 0xac0 }, { F_POW, 0xa86, 0xabe },
                                  { F_AVK, 0xa8c, 0xac4 }, { F_EYE, 0xa8a, 0xac2 } };
static const Slot pit_slots[] = { { F_MOVE, 0xb1e, 0xb4e }, { F_CTRL, 0xb1c, 0xb4c } };
