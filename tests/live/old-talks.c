
// Test builds only (PROBE_TALKS=old in ui-probe.sh): bargaining as it was before fa-2, to compare the two from one save. A better offer from another club ends the talks; a refusal is met halfway once, then with all he is worth.
BidStep bid_next(const BidTerms *now, int last, BidAnswer said, int *pay, BidDrop *why) {
    *why = DROP_NONE; if (said == ANSWER_WAIT || said == ANSWER_YES) return BID_WAIT;
    *why = said == ANSWER_NEVER || said == ANSWER_OUTBID ? DROP_NEVER : now->first > now->most || last >= now->most ? DROP_PRICE : DROP_NONE; if (*why) return BID_DROP;
    int next = !last ? now->first : last <= now->first ? last + (now->most - last) / 2 : now->most;
    *pay = next < now->first ? now->first : next; return BID_OFFER;
}
