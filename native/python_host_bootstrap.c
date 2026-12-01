/* Bind Mojo to the CPython library already hosting this extension. */
#include <dlfcn.h>
#include <stdlib.h>
#include <string.h>

static const char PYTHON_LIBRARY_ENV[] = "MOJO_PYTHON_LIBRARY";
static const char PYTHON_PATH_ENV[] = "PYTHONPATH";

extern void *moxi_python_host_initialize(void);

struct SavedEnvironment {
    const char *name;
    char *value;
};

static void *out_of_memory(void) {
    void *(*raise_memory_error)(void) = (void *(*)(void))dlsym(RTLD_DEFAULT, "PyErr_NoMemory");
    return raise_memory_error ? raise_memory_error() : NULL;
}

void *PyInit__moxi_host(void) {
    struct SavedEnvironment saved[] = {{PYTHON_LIBRARY_ENV, NULL}, {PYTHON_PATH_ENV, NULL}};
    const size_t count = sizeof(saved) / sizeof(saved[0]);
    for (size_t index = 0; index < count; ++index) {
        const char *value = getenv(saved[index].name);
        if (value) {
            saved[index].value = strdup(value);
            if (!saved[index].value) {
                for (size_t previous = 0; previous < index; ++previous) free(saved[previous].value);
                return out_of_memory();
            }
        }
    }

    /* No Python headers or configured libpython path are needed at build time.
     * dladdr handles both framework Python and a shared libpython installation.
     * The GIL is held by CPython while it calls the extension initializer.
     */
    Dl_info python;
    void *symbol = dlsym(RTLD_DEFAULT, "Py_IsInitialized");
    if (symbol && dladdr(symbol, &python) && python.dli_fname) {
        if (setenv(PYTHON_LIBRARY_ENV, python.dli_fname, 1) != 0) {
            for (size_t index = 0; index < count; ++index) free(saved[index].value);
            return out_of_memory();
        }
    }

    void *module = moxi_python_host_initialize();
    /* Mojo's first Python initialization also writes PYTHONPATH. Do not leak
     * either setting into the caller, including when initialization raises.
     */
    for (size_t index = 0; index < count; ++index) {
        if (saved[index].value) {
            setenv(saved[index].name, saved[index].value, 1);
            free(saved[index].value);
        } else {
            unsetenv(saved[index].name);
        }
    }
    return module;
}
