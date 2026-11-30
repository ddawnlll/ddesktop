#ifndef DD_APPS_H
#define DD_APPS_H

#include "dd_zar.h"

void    dd_apps_scan(void);
int32_t dd_apps_count(void);
int32_t dd_apps_name(int32_t idx, dd_bytes_t out);
int32_t dd_apps_cat(int32_t idx, dd_bytes_t out);
int32_t dd_apps_launch(int32_t idx);

#endif
