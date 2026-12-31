#pragma once
#include <stdbool.h>
// The price of a contract length other than the one he asked for, as the game judges an offer
// (CONTRACT_OFFER::compare_contract): each year past his ask is added to his demand at f x his
// worth, each year short of it is credited to the offer at h x his worth, where f and h follow his
// age at the deal's end and the length the game thinks right for him (get_adequate_salary_and_years);
// relievers get less for extra years. The rule's numbers are read from the running game (stove_init);
// without them only the length he asked for is offered.
typedef struct { double div_y, div_a, one, rp_mul, lo1, hi1, young_div, mid_div, old_v, yrs_div, lo2, hi2;
                 int pivot, pivot_gt, rp_pos, young_max, mid_max, mid_sub; bool ok; } LenRule;
int len_price(const LenRule *L, int aav, int dy, int y, int age, bool rp, int sal_a, int yrs_a);
