.pragma library

var _cache = Object.create(null)
var _count = 0
var _MAX_ENTRIES = 4096

function get(key) {
    return _cache[key] || null
}

function set(key, value) {
    if (!_cache[key]) {
        if (_count >= _MAX_ENTRIES) {
            _cache = Object.create(null)
            _count = 0
        }
        _count += 1
    }
    _cache[key] = value
}
