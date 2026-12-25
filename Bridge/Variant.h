// Included once per library. Each entry point uses that library's GDNative API table.
static godot_string gdString(NSString *text) {
    return gd->godot_string_chars_to_utf8_with_len(text.UTF8String,
        (godot_int)[text lengthOfBytesUsingEncoding:NSUTF8StringEncoding]);
}

static godot_variant variant(id value, int depth) {
    godot_variant result;
    if (depth > 32 || value == nil || value == NSNull.null) {
        gd->godot_variant_new_nil(&result);
    } else if ([value isKindOfClass:NSString.class]) {
        godot_string string = gdString(value);
        gd->godot_variant_new_string(&result, &string);
        gd->godot_string_destroy(&string);
    } else if ([value isKindOfClass:NSNumber.class]) {
        NSNumber *number = value;
        if (CFGetTypeID((__bridge CFTypeRef)number) == CFBooleanGetTypeID()) {
            gd->godot_variant_new_bool(&result, number.boolValue);
        } else if (CFNumberIsFloatType((__bridge CFNumberRef)number)) {
            gd->godot_variant_new_real(&result, number.doubleValue);
        } else {
            gd->godot_variant_new_int(&result, number.longLongValue);
        }
    } else if ([value isKindOfClass:NSArray.class]) {
        godot_array array;
        gd->godot_array_new(&array);
        for (id part in value) {
            godot_variant item = variant(part, depth + 1);
            gd->godot_array_append(&array, &item);
            gd->godot_variant_destroy(&item);
        }
        gd->godot_variant_new_array(&result, &array);
        gd->godot_array_destroy(&array);
    } else if ([value isKindOfClass:NSDictionary.class]) {
        godot_dictionary dict;
        gd->godot_dictionary_new(&dict);
        for (id key in value) {
            if (![key isKindOfClass:NSString.class] && ![key isKindOfClass:NSNumber.class]) continue;
            godot_variant k = variant(key, depth + 1);
            godot_variant v = variant([value objectForKey:key], depth + 1);
            gd->godot_dictionary_set(&dict, &k, &v);
            gd->godot_variant_destroy(&v);
            gd->godot_variant_destroy(&k);
        }
        gd->godot_variant_new_dictionary(&result, &dict);
        gd->godot_dictionary_destroy(&dict);
    } else if ([value isKindOfClass:NSData.class] && [value length] <= INT32_MAX) {
        NSData *bytes = value;
        godot_pool_byte_array array;
        gd->godot_pool_byte_array_new(&array);
        if (bytes.length) {
            gd->godot_pool_byte_array_resize(&array, (godot_int)bytes.length);
            godot_pool_byte_array_write_access *access =
                gd->godot_pool_byte_array_size(&array) == bytes.length ? gd->godot_pool_byte_array_write(&array) : NULL;
            uint8_t *destination = access ? gd->godot_pool_byte_array_write_access_ptr(access) : NULL;
            if (!destination) {
                if (access) gd->godot_pool_byte_array_write_access_destroy(access);
                gd->godot_pool_byte_array_destroy(&array);
                gd->godot_variant_new_nil(&result);
                return result;
            }
            memcpy(destination, bytes.bytes, bytes.length);
            gd->godot_pool_byte_array_write_access_destroy(access);
        }
        gd->godot_variant_new_pool_byte_array(&result, &array);
        gd->godot_pool_byte_array_destroy(&array);
    } else {
        gd->godot_variant_new_nil(&result);
    }
    return result;
}

static id foundation(const godot_variant *value, int depth) {
    if (depth > 32) return NSNull.null;
    switch (gd->godot_variant_get_type(value)) {
        case GODOT_VARIANT_TYPE_NIL: return NSNull.null;
        case GODOT_VARIANT_TYPE_BOOL: return @(gd->godot_variant_as_bool(value));
        case GODOT_VARIANT_TYPE_INT: return @(gd->godot_variant_as_int(value));
        case GODOT_VARIANT_TYPE_REAL: return @(gd->godot_variant_as_real(value));
        case GODOT_VARIANT_TYPE_VECTOR2: {
            godot_vector2 p = gd->godot_variant_as_vector2(value);
            return @{@"x": @(gd->godot_vector2_get_x(&p)), @"y": @(gd->godot_vector2_get_y(&p))};
        }
        case GODOT_VARIANT_TYPE_VECTOR3: {
            godot_vector3 p = gd->godot_variant_as_vector3(value);
            return @{@"x": @(gd->godot_vector3_get_axis(&p, GODOT_VECTOR3_AXIS_X)),
                     @"y": @(gd->godot_vector3_get_axis(&p, GODOT_VECTOR3_AXIS_Y)),
                     @"z": @(gd->godot_vector3_get_axis(&p, GODOT_VECTOR3_AXIS_Z))};
        }
        case GODOT_VARIANT_TYPE_RECT2: {
            godot_rect2 rect = gd->godot_variant_as_rect2(value);
            godot_vector2 p = gd->godot_rect2_get_position(&rect);
            godot_vector2 s = gd->godot_rect2_get_size(&rect);
            return @{@"x": @(gd->godot_vector2_get_x(&p)), @"y": @(gd->godot_vector2_get_y(&p)),
                     @"width": @(gd->godot_vector2_get_x(&s)), @"height": @(gd->godot_vector2_get_y(&s))};
        }
        case GODOT_VARIANT_TYPE_COLOR: {
            godot_color c = gd->godot_variant_as_color(value);
            return @{@"r": @(gd->godot_color_get_r(&c)), @"g": @(gd->godot_color_get_g(&c)),
                     @"b": @(gd->godot_color_get_b(&c)), @"a": @(gd->godot_color_get_a(&c))};
        }
        case GODOT_VARIANT_TYPE_DICTIONARY: {
            godot_dictionary dict = gd->godot_variant_as_dictionary(value);
            godot_array keys = gd->godot_dictionary_keys(&dict);
            NSMutableDictionary *map = [NSMutableDictionary dictionary];
            for (int i = 0; i < gd->godot_array_size(&keys); ++i) {
                const godot_variant *key = gd->godot_array_operator_index_const(&keys, i);
                id name = foundation(key, depth + 1);
                if (name == NSNull.null) continue;
                godot_variant v = gd->godot_dictionary_get(&dict, key);
                map[name] = foundation(&v, depth + 1);
                gd->godot_variant_destroy(&v);
            }
            gd->godot_array_destroy(&keys);
            gd->godot_dictionary_destroy(&dict);
            return map;
        }
        case GODOT_VARIANT_TYPE_POOL_BYTE_ARRAY: {
            godot_pool_byte_array bytes = gd->godot_variant_as_pool_byte_array(value);
            int size = gd->godot_pool_byte_array_size(&bytes);
            NSData *data = NSData.data;
            if (size > 0) {
                godot_pool_byte_array_read_access *access = gd->godot_pool_byte_array_read(&bytes);
                data = [NSData dataWithBytes:gd->godot_pool_byte_array_read_access_ptr(access) length:size];
                gd->godot_pool_byte_array_read_access_destroy(access);
            }
            gd->godot_pool_byte_array_destroy(&bytes);
            return data;
        }
        case GODOT_VARIANT_TYPE_POOL_STRING_ARRAY:
        case GODOT_VARIANT_TYPE_POOL_REAL_ARRAY:
        case GODOT_VARIANT_TYPE_POOL_INT_ARRAY:
        case GODOT_VARIANT_TYPE_POOL_COLOR_ARRAY:
        case GODOT_VARIANT_TYPE_POOL_VECTOR2_ARRAY:
        case GODOT_VARIANT_TYPE_POOL_VECTOR3_ARRAY:
        case GODOT_VARIANT_TYPE_ARRAY: {
            godot_array array = gd->godot_variant_as_array(value);
            NSMutableArray *items = [NSMutableArray array];
            for (int i = 0; i < gd->godot_array_size(&array); ++i) {
                [items addObject:foundation(gd->godot_array_operator_index_const(&array, i), depth + 1)];
            }
            gd->godot_array_destroy(&array);
            return items;
        }
        default: {
            godot_string text = gd->godot_variant_as_string(value);
            godot_char_string bytes = gd->godot_string_utf8(&text);
            NSString *string = [[NSString alloc] initWithBytes:gd->godot_char_string_get_data(&bytes)
                length:gd->godot_char_string_length(&bytes) encoding:NSUTF8StringEncoding];
            gd->godot_char_string_destroy(&bytes);
            gd->godot_string_destroy(&text);
            return string ?: @"";
        }
    }
}
