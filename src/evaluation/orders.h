// Batting orders from what each hitter is expected to do against the pitcher's hand (tests/hub-regression.c).
#pragma once
#include <stdbool.h>
typedef struct { double obp, slg, woba, speed; int hand; } OrderBat;              // speed 20-80; hand 1 right, 2 left, 3 switch
enum { ORDER_SABER, ORDER_CLASSIC, ORDER_BOOK, ORDER_GLOVE, ORDER_COUNT };        // ORDER_GLOVE: the saber order, with a fielding-first nine chosen before it
void order_lineup(int preset, const OrderBat *b, int order[9]);                   // order[spot] = index into b
double order_runs(const OrderBat *b, const int order[9]);                         // runs a game
void order_same_hand(const OrderBat *b, const int order[9], int *from, int *len); // the longest run of hitters from one side
