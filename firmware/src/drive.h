#pragma once
#include <stdbool.h>

bool drive_active(void);
int drive_enter(bool writable);
int drive_exit(void);
void drive_service(void);
