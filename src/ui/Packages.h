#pragma once
#import "Editor.h"
#include "../planning/packages.h"
BOOL append_packages(NSMutableString *text,const Packages *packages,
                     const ContractSet *sets,const Signings *signings,int ns,const Addition *rows,int nf,
                     const AdditionRoster *roster,const CtlRow *farm,NSMutableArray<NSNumber *> *targets,NSMutableArray *legs,BOOL (^current)(void));
