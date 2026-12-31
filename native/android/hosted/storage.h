#pragma once
#include <stdint.h>
typedef struct Storage Storage;
Storage *storage_create(void);
// Success transfers a malloc-owned path, or NULL for an unselected library.
int storage_select(int restore, int create, char **path);
void storage_close(Storage *);
int storage_refresh(Storage *);
Storage *current_storage(void);
enum { MAX_RECORD = 16 * 1024 * 1024 };
uint64_t storage_limit(Storage *);
