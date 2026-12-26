-- SubMatcher for mpv
-- Author: Aimad-LQ (Optimized & Enhanced)
-- Licensed under the MIT License
-- https://github.com/Aimad-LQ

-- Dependencies & State Variables
local mp = require("mp")
local utils = require("mp.utils")

local ram_cache = nil
local current_cached_dir = nil
local last_playlist_count = 0

-- Format priority: higher number = higher priority
local format_priority = { vtt = 1, srt = 2, ass = 3 }
local valid_extensions = { srt = true, ass = true, vtt = true }
local archive_extensions = { zip = true, rar = true, ["7z"] = true, tar = true }
local video_extensions = {
    mkv = true,
    mp4 = true,
    webm = true,
    avi = true,
    mov = true,
    flv = true,
    wmv = true,
    m4v = true,
    ts = true,
}

-- Subtitle subdirectory names to search (O(1) hash lookup)
local sub_dir_lookup = {
    ["sub"] = true,
    ["subs"] = true,
    ["subtitle"] = true,
    ["subtitles"] = true,
    ["[sub]"] = true,
    ["[subs]"] = true,
    ["[subtitle]"] = true,
    ["[subtitles]"] = true,
}

-- Static tag patterns for title cleaning (hoisted outside function to prevent GC churn)
local clean_tags = {
    "2160p",
    "1080p",
    "720p",
    "480p",
    "4k",
    "uhd",
    "hdr10",
    "hdr",
    "dovi",
    "remux",
    "bluray",
    "blu%-ray",
    "bdrip",
    "brrip",
    "web%-?dl",
    "webrip",
    "web",
    "hdtv",
    "x264",
    "x265",
    "hevc",
    "h264",
    "avc",
    "10bit",
    "8bit",
    "aac",
    "dts",
    "ac3",
    "eac3",
    "ddp%d*",
    "truehd",
    "atmos",
    "flac",
    "yts[%w%.]*",
    "yify",
    "rarbg",
    "psa",
    "sparks",
    "fgt",
    "evo",
    "pahe",
    "qxr",
    "extended",
    "remastered",
    "unrated",
    "director'?s? cut",
    "imax",
    "arabic",
    "ara",
    "ar",
    "english",
    "eng",
    "en",
    "french",
    "fre",
    "fra",
    "fr",
    "spanish",
    "spa",
    "es",
    "german",
    "ger",
    "deu",
    "de",
    "italian",
    "ita",
    "it",
    "turkish",
    "tur",
    "tr",
    "russian",
    "rus",
    "ru",
    "japanese",
    "jpn",
    "ja",
    "korean",
    "kor",
    "ko",
    "chinese",
    "chi",
    "zho",
    "zh",
    "portuguese",
    "por",
    "pt",
    "sub",
    "subs",
}

-- Universal language alias definitions (driven dynamically by mpv's --slang)
local lang_aliases = {
    ara = { "arabic", "ara", "ar" },
    ar = { "arabic", "ara", "ar" },
    eng = { "english", "eng", "en" },
    en = { "english", "eng", "en" },
    fre = { "french", "francais", "fre", "fra", "fr" },
    fra = { "french", "francais", "fre", "fra", "fr" },
    fr = { "french", "francais", "fre", "fra", "fr" },
    spa = { "spanish", "espanol", "spa", "es" },
    es = { "spanish", "espanol", "spa", "es" },
    ger = { "german", "deutsch", "ger", "deu", "de" },
    deu = { "german", "deutsch", "ger", "deu", "de" },
    de = { "german", "deutsch", "ger", "deu", "de" },
    ita = { "italian", "ita", "it" },
    it = { "italian", "ita", "it" },
    tur = { "turkish", "tur", "tr" },
    tr = { "turkish", "tur", "tr" },
    rus = { "russian", "rus", "ru" },
    ru = { "russian", "rus", "ru" },
    jpn = { "japanese", "jpn", "ja", "jp" },
    ja = { "japanese", "jpn", "ja", "jp" },
    jp = { "japanese", "jpn", "ja", "jp" },
    kor = { "korean", "kor", "ko", "kr" },
    ko = { "korean", "kor", "ko", "kr" },
    kr = { "korean", "kor", "ko", "kr" },
    chi = { "chinese", "chi", "zho", "chs", "cht", "zh", "cn" },
    zho = { "chinese", "chi", "zho", "chs", "cht", "zh", "cn" },
    zh = { "chinese", "chi", "zho", "chs", "cht", "zh", "cn" },
    por = { "portuguese", "ptbr", "por", "pt" },
    pt = { "portuguese", "ptbr", "por", "pt" },
    per = { "persian", "farsi", "per", "fas", "fa" },
    fas = { "persian", "farsi", "per", "fas", "fa" },
    fa = { "persian", "farsi", "per", "fas", "fa" },
    hin = { "hindi", "hin", "hi" },
    hi = { "hindi", "hin", "hi" },
    ind = { "indonesian", "ind", "id" },
    id = { "indonesian", "ind", "id" },
}

local cached_slang_groups = nil

local function build_slang_groups(slang_val)
    local raw = slang_val
    if raw == nil then
        raw = mp.get_property_native("slang")
    end

    local codes = {}
    if type(raw) == "table" then
        for i = 1, #raw do
            codes[#codes + 1] = raw[i]
        end
    elseif type(raw) == "string" and raw ~= "" then
        for tok in raw:gmatch("[^,]+") do
            codes[#codes + 1] = tok
        end
    end

    local groups = {}
    local seen_canonical = {}

    for i = 1, #codes do
        local c = codes[i]:lower():gsub("^%s+", ""):gsub("%s+$", "")
        if c ~= "" then
            local tokens = lang_aliases[c] or { c }
            local canonical = tokens[1]
            if not seen_canonical[canonical] then
                seen_canonical[canonical] = true
                local pats = {}
                for j = 1, #tokens do
                    local w = tokens[j]:gsub("(%W)", "%%%1")
                    pats[#pats + 1] = "[%.%_%-%[%]%(%s]" .. w .. "[%.%_%-%)%]%s]"
                    pats[#pats + 1] = "[%.%_%-%[%]%(%s]" .. w .. "$"
                    pats[#pats + 1] = "^" .. w .. "[%.%_%-%)%]%s]"
                    pats[#pats + 1] = "^" .. w .. "$"
                end
                groups[#groups + 1] = pats
            end
        end
    end

    return groups
end

mp.observe_property("slang", "native", function(_, val)
    cached_slang_groups = build_slang_groups(val)
    ram_cache = nil
end)

-- Return preferred language rank based on mpv --slang (1 = top preference, 999 = unmatched)
local function get_lang_rank(name)
    if not cached_slang_groups then
        cached_slang_groups = build_slang_groups(nil)
    end
    if #cached_slang_groups == 0 then
        return 999
    end
    local l = name:lower()
    for rank = 1, #cached_slang_groups do
        local pats = cached_slang_groups[rank]
        for j = 1, #pats do
            if l:find(pats[j]) then
                return rank
            end
        end
    end
    return 999
end

-- Clean movie/media title by stripping year, resolution, codecs, and release groups
local function get_clean_title(filename)
    local name = filename:match("(.+)%.[^%.]+$") or filename
    name = name:lower()

    local title, year = name:match("^(.-)[%s%.%-_%[%]%(]+(19%d%d)[%s%.%-_%[%]%)%]]")
    if not title then
        title, year = name:match("^(.-)[%s%.%-_%[%]%(]+(20%d%d)[%s%.%-_%[%]%)%]]")
    end
    if not title then
        title, year = name:match("^(.-)[%s%.%-_%[%]%(]+(19%d%d)$")
        if not title then
            title, year = name:match("^(.-)[%s%.%-_%[%]%(]+(20%d%d)$")
        end
    end

    if title and #title >= 2 then
        name = title
    end

    for i = 1, #clean_tags do
        local tag = clean_tags[i]
        name = name:gsub("[%s%.%-_%[%]%(%)]" .. tag .. "[%s%.%-_%[%]%(%)]", " ")
        name = name:gsub("[%s%.%-_%[%]%(%)]" .. tag .. "$", "")
        name = name:gsub("^" .. tag .. "[%s%.%-_%[%]%(%)]", "")
    end

    name = name:gsub("[%p%c]", " ")
    name = name:gsub("%s+", " "):gsub("^%s+", ""):gsub("%s+$", "")
    return name, year
end

-- Filename Parsing Logic
local function parse_filename(filename)
    local no_ext = filename:match("(.+)%.[^%.]+$") or filename
    local exact_lower = string.lower(no_ext)

    local crc = no_ext:match("%[(%x%x%x%x%x%x%x%x)%]")

    -- Remove bracket groups containing resolution (with p/i suffix) — safe per-bracket
    local safe_name = no_ext
        :gsub("%[[^%]]*1080[pPiI][^%]]*%]", "")
        :gsub("%[[^%]]*720[pPiI][^%]]*%]", "")
        :gsub("%[[^%]]*480[pPiI][^%]]*%]", "")
        :gsub("%[[^%]]*2160[pPiI][^%]]*%]", "")
        -- Remove bracket groups with resolution format [1920x1080] etc.
        :gsub("%[%d+[xX]%d+%]", "")
        -- Remove bracket groups containing codec info (case-insensitive)
        :gsub(
            "%[[^%]]*[hHxX]%.?26[45][^%]]*%]",
            ""
        )
        :gsub("%[[^%]]*[hH][eE][vV][cC][^%]]*%]", "")
        :gsub("%[[^%]]*[aA][vV][cC][^%]]*%]", "")
        -- Remove standalone resolution outside brackets
        :gsub("(%W)1080[pPiI]", "%1")
        :gsub("(%W)720[pPiI]", "%1")
        :gsub("(%W)480[pPiI]", "%1")
        :gsub("(%W)2160[pPiI]", "%1")

    local s, e = safe_name:match("[Ss](%d+)[%s%.%-_]*[Ee](%d+%.?%d*)")
    if not s then
        s = safe_name:match("[Ss]eason[%s%.%-_]*(%d+)")
            or safe_name:match("%[[Ss](%d+)%s*%-")
            or safe_name:match("(%d+)[Xx]%d+")
    end

    local season_ep = safe_name:match("%[[Ss]%d+%s*%-%s*0*(%d+%.?%d*)")

    -- Only match brackets containing a standalone episode number (< 1900)
    -- Skip resolution-like patterns (e.g. [1920x1080])
    local bracket_v2 = nil
    for num_str in safe_name:gmatch("%[%s*(0*%d+%.?%d*)[Vv]?%d*%s*%]") do
        local num = tonumber(num_str)
        if num and num < 1900 and not safe_name:match("%[%d+[xX]" .. num_str:gsub("(%W)", "%%%1") .. "%]") then
            bracket_v2 = num_str
            break
        end
    end

    -- Only match when full "END" word is present
    local bracket_end = safe_name:match("%[%s*0*(%d+%.?%d*)%s*[Ee][Nn][Dd]%s*%]")
    local x_format = safe_name:match("%d+[Xx]0*(%d+%.?%d*)")

    local clean_name = safe_name:gsub("%b[]", " "):gsub("%b()", " "):gsub("^%s+", ""):gsub("%s+$", "")
    local strict_num = clean_name:match("^0*(%d+%.?%d*)[Vv]?%d*$")

    -- Strip codec, audio channel, bit-depth, and year tokens so movie tags never masquerade as episode numbers
    local ep_scan = clean_name
        :gsub("[hHxX]%.?26[45]", " ")
        :gsub("[aA][vV]1", " ")
        :gsub("[hH][dD][rR]10%+?", " ")
        :gsub("[dD][dD][pP]?[%s%.%-_]*[257]%.1", " ")
        :gsub("[aA][aA][cC][%s%.%-_]*[257]%.%d", " ")
        :gsub("[eE]?[aA][cC]3", " ")
        :gsub("(%W)[257]%.1(%W)", "%1 %2")
        :gsub("(%W)2%.0(%W)", "%1 %2")
        :gsub("10%-?[bB][iI][tT]", " ")
        :gsub("8%-?[bB][iI][tT]", " ")

    local clean_t, yr = get_clean_title(filename)
    if yr then
        ep_scan = ep_scan:gsub("[%s%.%-_]+" .. yr .. ".*$", "")
    end

    local ep_str = ep_scan:match("[Ee]pisode[ %._%-]*0*(%d+%.?%d*)")
        or ep_scan:match("[Ee]p%.?[ %._%-]*0*(%d+%.?%d*)")
        or ep_scan:match("[%s%.%-_][Ee]0*(%d+%.?%d*)[Vv]?%d*[%s%.%-_]")
        or ep_scan:match("[%s%.%-_][Ee]0*(%d+%.?%d*)[Vv]?%d*$")
        or ep_scan:match("^[Ee]0*(%d+%.?%d*)[Vv]?%d*[%s%.%-_]")
        or ep_scan:match("^[Ee]0*(%d+%.?%d*)[Vv]?%d*$")
        or ep_scan:match("[ %._]%-%s*0*(%d+%.?%d*)[Vv]?%d*")
        or ep_scan:match("^0*(%d+%.?%d*)%s+%-")

    if not ep_str and not yr then
        local bare_ep = ep_scan:match("[ %._](0%d+)[Vv]?%d*[%s%._]")
            or ep_scan:match("[ %._](0%d+)[Vv]?%d*$")
            or ep_scan:match("[ %._]0*(%d+)[Vv]?%d*$")
        if bare_ep and tonumber(bare_ep) and tonumber(bare_ep) < 1900 then
            ep_str = bare_ep
        end
    end

    local ep_num = (season_ep and tonumber(season_ep))
        or (bracket_end and tonumber(bracket_end))
        or (bracket_v2 and tonumber(bracket_v2))
        or (x_format and tonumber(x_format))
        or (ep_str and tonumber(ep_str))
        or (e and tonumber(e))
        or (strict_num and tonumber(strict_num) and tonumber(strict_num) < 1900 and tonumber(strict_num))
        or nil

    local s_e_key = nil
    if s and (e or ep_num) then
        local e_val = e or tostring(ep_num)
        local e_clean = e_val:gsub("^0+(%d)", "%1")
        s_e_key = string.format("s%02de%s", tonumber(s), e_clean)
    end

    return {
        exact = exact_lower,
        crc = crc and string.upper(crc) or nil,
        se = s_e_key,
        season = s and tonumber(s) or nil,
        ep = ep_num,
        clean_title = clean_t,
        year = yr,
        lang_rank = get_lang_rank(no_ext),
    }
end

-- Get format score for priority sorting (higher = better)
local function get_format_score(ext_lower)
    return ext_lower and format_priority[ext_lower] or 0
end

-- Insert into index only if new entry has higher priority
local function index_insert(index, key, entry, source_priority, format_score, lang_rank, season)
    if key == nil then
        return
    end

    local existing = index[key]
    if not existing then
        index[key] = {
            entry = entry,
            priority = source_priority,
            score = format_score,
            lang_rank = lang_rank,
            season = season,
        }
    else
        -- Priority hierarchy: 1) Directory priority -> 2) Preferred language rank -> 3) Format score
        if
            source_priority > existing.priority
            or (source_priority == existing.priority and lang_rank < existing.lang_rank)
            or (
                source_priority == existing.priority
                and lang_rank == existing.lang_rank
                and format_score > existing.score
            )
        then
            index[key] = {
                entry = entry,
                priority = source_priority,
                score = format_score,
                lang_rank = lang_rank,
                season = season,
            }
        end
    end
end

-- Ultra-fast Pure Lua ZIP Central Directory reader (0.1ms, zero subprocess overhead, cross-platform)
local function read_zip_entries_native(zip_path)
    local f = io.open(zip_path, "rb")
    if not f then
        return nil
    end

    local size = f:seek("end")
    if not size or size < 22 then
        f:close()
        return nil
    end

    local read_len = math.min(size, 65557)
    f:seek("set", size - read_len)
    local tail = f:read(read_len)
    if not tail then
        f:close()
        return nil
    end

    local eocd_pos = nil
    for i = #tail - 21, 1, -1 do
        if
            tail:byte(i) == 0x50
            and tail:byte(i + 1) == 0x4b
            and tail:byte(i + 2) == 0x05
            and tail:byte(i + 3) == 0x06
        then
            eocd_pos = i
            break
        end
    end

    if not eocd_pos then
        f:close()
        return nil
    end

    local b1, b2, b3, b4 = tail:byte(eocd_pos + 12, eocd_pos + 15)
    local cd_size = b1 + b2 * 256 + b3 * 65536 + b4 * 16777216
    local o1, o2, o3, o4 = tail:byte(eocd_pos + 16, eocd_pos + 19)
    local cd_offset = o1 + o2 * 256 + o3 * 65536 + o4 * 16777216

    if cd_offset == 0xFFFFFFFF or cd_size == 0xFFFFFFFF or cd_offset + cd_size > size then
        f:close()
        return nil
    end

    f:seek("set", cd_offset)
    local cd_data = f:read(cd_size)
    f:close()
    if not cd_data or #cd_data < cd_size then
        return nil
    end

    local entries = {}
    local pos = 1
    local len = #cd_data
    while pos + 45 <= len do
        if
            cd_data:byte(pos) ~= 0x50
            or cd_data:byte(pos + 1) ~= 0x4b
            or cd_data:byte(pos + 2) ~= 0x01
            or cd_data:byte(pos + 3) ~= 0x02
        then
            break
        end
        local n1, n2 = cd_data:byte(pos + 28, pos + 29)
        local name_len = n1 + n2 * 256
        local e1, e2 = cd_data:byte(pos + 30, pos + 31)
        local extra_len = e1 + e2 * 256
        local c1, c2 = cd_data:byte(pos + 32, pos + 33)
        local comment_len = c1 + c2 * 256

        local name_start = pos + 46
        local name_end = name_start + name_len - 1
        if name_end > len then
            break
        end

        entries[#entries + 1] = cd_data:sub(name_start, name_end)
        pos = name_end + 1 + extra_len + comment_len
    end

    return entries
end

-- Cross-platform archive listing (Pure Lua for .zip, bsdtar/unzip/7z fallback for .rar/.7z/.tar)
local function list_archive_entries(archive_path)
    local ext = archive_path:match("%.([^%.]+)$")
    local ext_lower = ext and string.lower(ext) or ""
    if ext_lower == "zip" then
        local native_list = read_zip_entries_native(archive_path)
        if native_list and #native_list > 0 then
            return native_list
        end
    end

    local fallbacks = {
        { "tar", "-tf", archive_path },
        { "bsdtar", "-tf", archive_path },
        (ext_lower == "zip") and { "unzip", "-Z1", archive_path } or nil,
        { "7z", "l", "-ba", "-slt", archive_path },
    }

    for _, args in ipairs(fallbacks) do
        if args then
            local res = utils.subprocess({ args = args, cancellable = false })
            if res and res.status == 0 and res.stdout and res.stdout ~= "" then
                local list = {}
                local is_7z = (args[1] == "7z")
                for line in res.stdout:gmatch("[^\r\n]+") do
                    if is_7z then
                        local p = line:match("^Path = (.+)$")
                        if p then
                            list[#list + 1] = p
                        end
                    else
                        list[#list + 1] = line
                    end
                end
                if #list > 0 then
                    return list
                end
            end
        end
    end
    return nil
end

-- Index all subtitle files from a compressed archive
local function index_archive(archive_path, index, source_priority)
    local raw_entries = list_archive_entries(archive_path)
    if not raw_entries then
        return false
    end

    local has_subs = false
    for _, line in ipairs(raw_entries) do
        line = line:gsub("^%s+", ""):gsub("%s+$", "")
        -- Skip directories and macOS metadata files (__MACOSX / ._)
        if not line:match("[/\\]$") and not line:find("__MACOSX", 1, true) then
            local fname = line:match("([^/\\]+)$") or line
            if not fname:match("^%.%_") then
                local ext = fname:match("%.([^%.]+)$")
                local ext_lower = ext and string.lower(ext)

                if ext_lower and valid_extensions[ext_lower] then
                    has_subs = true
                    local parsed = parse_filename(fname)
                    local f_score = get_format_score(ext_lower)
                    local entry = { dir = archive_path, name = line, is_archive = true }

                    index_insert(
                        index.exact,
                        parsed.exact,
                        entry,
                        source_priority,
                        f_score,
                        parsed.lang_rank,
                        parsed.season
                    )
                    index_insert(
                        index.crc,
                        parsed.crc,
                        entry,
                        source_priority,
                        f_score,
                        parsed.lang_rank,
                        parsed.season
                    )
                    index_insert(index.se, parsed.se, entry, source_priority, f_score, parsed.lang_rank, parsed.season)
                    index_insert(index.ep, parsed.ep, entry, source_priority, f_score, parsed.lang_rank, parsed.season)

                    index.all_subs[#index.all_subs + 1] = {
                        entry = entry,
                        parsed = parsed,
                        priority = source_priority,
                        format_score = f_score,
                    }
                end
            end
        end
    end
    return has_subs
end

-- Index all subtitle files from a single directory
local function index_directory(dir, index, source_priority)
    local files = utils.readdir(dir, "files")
    if not files then
        return false
    end

    local has_subs = false
    local v_count = 0
    for i = 1, #files do
        local f = files[i]
        local ext = f:match("%.([^%.]+)$")
        local ext_lower = ext and string.lower(ext)

        if ext_lower then
            if video_extensions[ext_lower] then
                v_count = v_count + 1
            elseif valid_extensions[ext_lower] then
                has_subs = true
                local parsed = parse_filename(f)
                local f_score = get_format_score(ext_lower)
                local entry = { dir = dir, name = f }

                index_insert(
                    index.exact,
                    parsed.exact,
                    entry,
                    source_priority,
                    f_score,
                    parsed.lang_rank,
                    parsed.season
                )
                index_insert(index.crc, parsed.crc, entry, source_priority, f_score, parsed.lang_rank, parsed.season)
                index_insert(index.se, parsed.se, entry, source_priority, f_score, parsed.lang_rank, parsed.season)
                index_insert(index.ep, parsed.ep, entry, source_priority, f_score, parsed.lang_rank, parsed.season)

                index.all_subs[#index.all_subs + 1] = {
                    entry = entry,
                    parsed = parsed,
                    priority = source_priority,
                    format_score = f_score,
                }
            elseif archive_extensions[ext_lower] then
                -- Skip massive archives (> 50MB) so video loading never freezes
                local archive_path = utils.join_path(dir, f)
                local info = utils.file_info(archive_path)
                if not info or not info.size or info.size <= 52428800 then
                    if index_archive(archive_path, index, source_priority) then
                        has_subs = true
                    end
                end
            end
        end
    end
    if source_priority == 2 then
        index.video_count = v_count
    end
    return has_subs
end

-- Find subtitle subdirectories inside the parent directory
local function find_sub_dirs(parent_dir)
    local found = {}
    local entries = utils.readdir(parent_dir, "dirs")
    if not entries then
        return found
    end

    for i = 1, #entries do
        local lower_name = string.lower(entries[i])
        if sub_dir_lookup[lower_name] then
            found[#found + 1] = utils.join_path(parent_dir, entries[i])
        end
    end
    return found
end

-- Directory Indexing & Caching (with subdirectory support)
local function build_directory_index(dir)
    local index = { exact = {}, crc = {}, se = {}, ep = {}, all_subs = {}, video_count = 0 }
    local has_any_subs = false

    -- Step 1: Index subdirectories first (lower priority = 1)
    local sub_dirs = find_sub_dirs(dir)
    for i = 1, #sub_dirs do
        if index_directory(sub_dirs[i], index, 1) then
            has_any_subs = true
        end
    end

    -- Step 2: Index main directory (higher priority = 2, overwrites subdirs on conflict)
    if index_directory(dir, index, 2) then
        has_any_subs = true
    end

    return has_any_subs and index or nil
end

-- Smart matching for standalone movies (fuzzy title match or single-video folder fallback)
local function find_movie_match(parsed_vid, cache_idx)
    if not cache_idx or not cache_idx.all_subs or #cache_idx.all_subs == 0 then
        return nil
    end
    if parsed_vid.se or parsed_vid.ep then
        return nil
    end -- Do not match movies for series/anime

    local vid_title = parsed_vid.clean_title
    local vid_year = parsed_vid.year
    local all_subs = cache_idx.all_subs

    local best_entry = nil
    local best_score = -1

    -- Stage 1: Clean Title Matching
    if vid_title and #vid_title >= 2 then
        for i = 1, #all_subs do
            local sub = all_subs[i]
            local sub_title = sub.parsed.clean_title
            local title_matched = false

            if sub_title and #sub_title >= 2 then
                if
                    sub_title == vid_title
                    or (#vid_title >= 4 and sub_title:find(vid_title, 1, true) == 1)
                    or (#sub_title >= 4 and vid_title:find(sub_title, 1, true) == 1)
                then
                    title_matched = true
                end
            end

            if title_matched then
                local score = sub.priority * 100 + sub.format_score * 10
                if vid_year and sub.parsed.year and vid_year == sub.parsed.year then
                    score = score + 50
                end
                if sub.parsed.lang_rank and sub.parsed.lang_rank < 999 then
                    score = score + math.max(5, 35 - (sub.parsed.lang_rank * 10))
                end
                if score > best_score then
                    best_score = score
                    best_entry = sub.entry
                end
            end
        end
    end

    if best_entry then
        return best_entry
    end

    -- Stage 2: Single-Video Folder Heuristic
    -- If there is exactly ONE video file in the folder, pick the best subtitle
    if cache_idx.video_count == 1 then
        for i = 1, #all_subs do
            local sub = all_subs[i]
            local score = sub.priority * 100 + sub.format_score * 10
            if sub.parsed.lang_rank and sub.parsed.lang_rank < 999 then
                score = score + math.max(10, 60 - (sub.parsed.lang_rank * 10))
            end
            if score > best_score then
                best_score = score
                best_entry = sub.entry
            end
        end
    end

    return best_entry
end

-- Statebox Integration
mp.observe_property("playlist-count", "number", function(_, count)
    if count and count ~= last_playlist_count then
        ram_cache = nil
        last_playlist_count = count
    end
end)

-- Resolve an index entry to a full file path
local function resolve_match(match)
    if not match then
        return nil
    end
    local entry = match.entry or match
    if entry.is_archive then
        -- mpv archive protocol requires forward slashes for the archive file path
        local archive_path = entry.dir:gsub("\\", "/")
        return string.format("archive://%s|%s", archive_path, entry.name)
    end
    if entry.dir and entry.name then
        return utils.join_path(entry.dir, entry.name)
    end
    return nil
end

-- Main Event Handler
local function on_file_loaded()
    local path = mp.get_property("path")
    if not path or path:find("://", 1, true) then
        return
    end

    local dir, filename = utils.split_path(path)
    if not dir or not filename then
        return
    end

    local tracks = mp.get_property_native("track-list")
    if tracks then
        for i = 1, #tracks do
            if tracks[i].type == "sub" and tracks[i].external then
                return
            end
        end
    end

    if current_cached_dir ~= dir then
        ram_cache = nil
        current_cached_dir = dir
    end

    if not ram_cache then
        ram_cache = build_directory_index(dir)
    end

    if not ram_cache then
        return
    end

    local parsed_vid = parse_filename(filename)
    local ep_match = parsed_vid.ep and ram_cache.ep[parsed_vid.ep]
    if ep_match and parsed_vid.season and ep_match.season and ep_match.season ~= parsed_vid.season then
        ep_match = nil
    end

    local match = ram_cache.exact[parsed_vid.exact]
        or (parsed_vid.crc and ram_cache.crc[parsed_vid.crc])
        or (parsed_vid.se and ram_cache.se[parsed_vid.se])
        or ep_match
        or find_movie_match(parsed_vid, ram_cache)

    local sub_path = resolve_match(match)
    if sub_path then
        mp.commandv("sub-add", sub_path)
    end
end

mp.register_event("file-loaded", on_file_loaded)
