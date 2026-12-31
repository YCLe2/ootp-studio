#pragma once
#import <Foundation/Foundation.h>
NSString *trade_save_file(const char *save, const char *ext);
void trade_log_append(const char *save, NSDictionary *rec);
NSArray *trade_read_lines(NSString *path);
NSString *trade_journal_last(const char *save, NSString *key);
void trade_journal(const char *save, NSString *key, NSString *stage, NSDictionary *extra);
