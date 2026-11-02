#include <stdint.h>
#include <stdbool.h>
// AttributeGraph calls that return structs by value; Swift needs the C shapes to call them through dlsym.
typedef struct { const void *value; bool changed; } SpikeAGValue;
typedef SpikeAGValue (*SpikeAGGetValue)(uint32_t attribute, uint32_t options, const void *type);
typedef struct { const void *type; const void *body; } SpikeAGAttributeInfo;
typedef SpikeAGAttributeInfo (*SpikeAGGetAttributeInfo)(uint32_t attribute);
