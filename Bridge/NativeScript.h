// The generated translation unit supplies unique Swift class and C symbol names.
#import <Foundation/Foundation.h>
#include <gdnative_api_struct.gen.h>

static const godot_gdnative_core_api_struct *gd;
static const godot_gdnative_ext_nativescript_api_struct *ns;
static NSDictionary *contract;
#include "Variant.h"

@interface RMB_SERVICE : NSObject
- (instancetype)initWithEmit:(void (^)(NSString *, NSArray *))emit;
- (id)call:(NSString *)method args:(NSArray *)arguments;
- (void)close;
@end

@interface RMB_INSTANCE : NSObject
@property(nonatomic, strong) RMB_SERVICE *service;
@property(nonatomic, copy) NSString *className;
@property(atomic, assign) godot_object *owner;
@end
@implementation RMB_INSTANCE
@end

static void deliver(RMB_INSTANCE *instance, NSString *signal, NSArray *items) {
    if (!gd || !instance || !contract[@"signals"][signal] ||
        [contract[@"signals"][signal] count] != items.count || items.count > 8) return;
    // Keep the Reference alive even if the last GDScript owner drops it inside the callback.
    godot_variant target, arguments[9];
    const godot_variant *pointers[9];
    @synchronized (instance) {
        if (!instance.owner) return;
        gd->godot_variant_new_object(&target, instance.owner);
    }
    for (NSUInteger i = 0; i <= items.count; ++i) {
        arguments[i] = variant(i ? items[i - 1] : signal, 0);
        pointers[i] = &arguments[i];
    }
    godot_string method = gdString(@"emit_signal");
    godot_variant result = gd->godot_variant_call(&target, &method, pointers, (int)items.count + 1, NULL);
    gd->godot_variant_destroy(&result);
    gd->godot_string_destroy(&method);
    for (NSUInteger i = 0; i <= items.count; ++i) gd->godot_variant_destroy(&arguments[i]);
    gd->godot_variant_destroy(&target);
}

static void *create(godot_object *owner, void *unused) {
    if (!NSThread.isMainThread) return NULL;
    RMB_INSTANCE *instance = [RMB_INSTANCE new];
    instance.className = contract[@"class"];
    instance.owner = owner;
    __weak RMB_INSTANCE *weakInstance = instance;
    instance.service = [[RMB_SERVICE alloc] initWithEmit:^(NSString *name, NSArray *values) {
        dispatch_async(dispatch_get_main_queue(), ^{ deliver(weakInstance, name, values); });
    }];
    [NSNotificationCenter.defaultCenter postNotificationName:@"RMBServiceReady" object:instance.className];
    return (__bridge_retained void *)instance;
}

static void destroy(godot_object *owner, void *unused, void *userdata) {
    RMB_INSTANCE *instance = (__bridge_transfer RMB_INSTANCE *)userdata;
    if (!instance) return;
    @synchronized (instance) { instance.owner = NULL; }
    void (^stop)(void) = ^{
        [NSNotificationCenter.defaultCenter postNotificationName:@"RMBServiceClosed" object:instance.className];
        [instance.service close];
        instance.service = nil;
    };
    if (NSThread.isMainThread) stop();
    else dispatch_async(dispatch_get_main_queue(), stop);
}

static BOOL tryCall(godot_variant **argv) {
    if (gd->godot_variant_get_type(argv[0]) != GODOT_VARIANT_TYPE_OBJECT ||
        !gd->godot_variant_as_object(argv[0]) ||
        gd->godot_variant_get_type(argv[1]) != GODOT_VARIANT_TYPE_STRING ||
        gd->godot_variant_get_type(argv[2]) != GODOT_VARIANT_TYPE_ARRAY) return NO;
    godot_string method = gd->godot_variant_as_string(argv[1]);
    godot_array args = gd->godot_variant_as_array(argv[2]);
    int count = gd->godot_array_size(&args);
    const godot_variant **values = count ? calloc((size_t)count, sizeof(*values)) : NULL;
    godot_variant *snapshot = count ? calloc((size_t)count, sizeof(*snapshot)) : NULL;
    int copied = 0;
    BOOL ok = NO;
    @try {
        if ((!count || (values && snapshot)) && gd->godot_variant_has_method(argv[0], &method)) {
            // The called method can resize its caller's original array.
            for (; copied < count; ++copied) {
                snapshot[copied] = gd->godot_array_get(&args, copied);
                values[copied] = &snapshot[copied];
            }
            godot_variant_call_error error = {0};
            godot_variant ret = gd->godot_variant_call(argv[0], &method, values, count, &error);
            gd->godot_variant_destroy(&ret);
            ok = error.error == GODOT_CALL_ERROR_CALL_OK;
        }
    } @catch (NSException *exception) {
        ok = NO;
    }
    for (int i = 0; i < copied; ++i) gd->godot_variant_destroy(&snapshot[i]);
    free(snapshot);
    free(values);
    gd->godot_array_destroy(&args);
    gd->godot_string_destroy(&method);
    return ok;
}

static godot_variant invoke(godot_object *owner, void *data, void *userdata, int argc, godot_variant **argv) {
    @autoreleasepool {
        RMB_INSTANCE *instance = (__bridge RMB_INSTANCE *)userdata;
        NSString *name = (__bridge NSString *)data;
        id arity = contract[@"methods"][name];
        BOOL range = [arity isKindOfClass:NSArray.class];
        int minimum = [(range ? arity[0] : arity) intValue];
        int maximum = [(range ? arity[1] : arity) intValue];
        if (!NSThread.isMainThread || !instance.owner || argc < minimum || argc > maximum) {
            gd->godot_print_error("Invalid argument count or thread", name.UTF8String, "RMB", 0);
            return variant(nil, 0);
        }
        if ([name isEqualToString:@"try_call"] && argc == 3) return variant(@(tryCall(argv)), 0);
        NSMutableArray *arguments = [NSMutableArray arrayWithCapacity:argc];
        for (int i = 0; i < argc; ++i) [arguments addObject:foundation(argv[i], 0)];
        @try {
            return variant([instance.service call:name args:arguments], 0);
        } @catch (NSException *exception) {
            gd->godot_print_error("SDK rejected operation", name.UTF8String, "RMB", 0);
            return variant(nil, 0);
        }
    }
}

static godot_variant readProperty(godot_object *owner, void *data, void *userdata) {
    NSString *name = (__bridge NSString *)data;
    if (contract[@"constants"][name]) return variant(contract[@"constants"][name], 0);
    return invoke(owner, (__bridge void *)contract[@"properties"][name][@"get"], userdata, 0, NULL);
}

static void writeProperty(godot_object *owner, void *data, void *userdata, godot_variant *value) {
    NSString *name = (__bridge NSString *)data;
    NSString *setter = contract[@"properties"][name][@"set"];
    if (!setter) return;
    godot_variant result = invoke(owner, (__bridge void *)setter, userdata, 1, &value);
    gd->godot_variant_destroy(&result);
}

static void registerSignal(void *handle, const char *type, NSString *name, NSArray *params) {
    NSDictionary *types = @{@"int": @(GODOT_VARIANT_TYPE_INT), @"bool": @(GODOT_VARIANT_TYPE_BOOL),
        @"real": @(GODOT_VARIANT_TYPE_REAL), @"string": @(GODOT_VARIANT_TYPE_STRING),
        @"dictionary": @(GODOT_VARIANT_TYPE_DICTIONARY), @"array": @(GODOT_VARIANT_TYPE_ARRAY)};
    godot_signal_argument args[8] = {0};
    godot_signal signal = {.name = gdString(name), .args = args, .num_args = (int)params.count};
    for (NSUInteger i = 0; i < params.count; ++i) {
        args[i].name = gdString(params[i][0]);
        args[i].type = [types[params[i][1]] intValue];
        args[i].usage = GODOT_PROPERTY_USAGE_DEFAULT;
        gd->godot_string_new(&args[i].hint_string);
        gd->godot_variant_new_nil(&args[i].default_value);
    }
    ns->godot_nativescript_register_signal(handle, type, &signal);
    for (NSUInteger i = 0; i < params.count; ++i) {
        gd->godot_string_destroy(&args[i].name);
        gd->godot_string_destroy(&args[i].hint_string);
        gd->godot_variant_destroy(&args[i].default_value);
    }
    gd->godot_string_destroy(&signal.name);
}

#define RMB_EXPORT __attribute__((visibility("default"), used))
RMB_EXPORT void RMB_INIT(godot_gdnative_init_options *options) {
    gd = options->api_struct;
    for (unsigned int i = 0; i < gd->num_extensions; ++i) {
        const godot_gdnative_api_struct *ext = gd->extensions[i];
        if (ext->type == GDNATIVE_EXT_NATIVESCRIPT && ext->version.major == 1) {
            ns = (const godot_gdnative_ext_nativescript_api_struct *)ext;
            break;
        }
    }
}

RMB_EXPORT void RMB_REGISTER(void *handle) {
    if (!ns) return;
    NSData *json = [RMB_JSON dataUsingEncoding:NSUTF8StringEncoding];
    contract = [NSJSONSerialization JSONObjectWithData:json options:0 error:NULL];
    const char *type = [contract[@"class"] UTF8String];
    if (!type) return;
    ns->godot_nativescript_register_class(handle, type, "Reference",
        (godot_instance_create_func){.create_func = create},
        (godot_instance_destroy_func){.destroy_func = destroy});
    // The static contract retains the names used as method_data until GDNative terminates.
    for (NSString *name in contract[@"methods"]) {
        ns->godot_nativescript_register_method(handle, type, name.UTF8String,
            (godot_method_attributes){.rpc_type = GODOT_METHOD_RPC_MODE_DISABLED},
            (godot_instance_method){.method = invoke, .method_data = (__bridge void *)name});
    }
    for (NSString *name in contract[@"signals"]) {
        registerSignal(handle, type, name, contract[@"signals"][name]);
    }
    for (NSString *group in @[@"properties", @"constants"]) {
        for (NSString *name in contract[group]) {
            godot_property_attributes attr = {.type = GODOT_VARIANT_TYPE_INT,
                .usage = GODOT_PROPERTY_USAGE_NO_INSTANCE_STATE};
            attr.default_value = variant(contract[@"constants"][name] ?: @0, 0);
            gd->godot_string_new(&attr.hint_string);
            ns->godot_nativescript_register_property(handle, type, name.UTF8String, &attr,
                (godot_property_set_func){.set_func = writeProperty, .method_data = (__bridge void *)name},
                (godot_property_get_func){.get_func = readProperty, .method_data = (__bridge void *)name});
            gd->godot_string_destroy(&attr.hint_string);
            gd->godot_variant_destroy(&attr.default_value);
        }
    }
}

RMB_EXPORT void RMB_TERMINATE(godot_gdnative_terminate_options *options) {
    contract = nil;
    ns = NULL;
    gd = NULL;
}
