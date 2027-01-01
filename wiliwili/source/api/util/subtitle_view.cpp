//
// Subtitle list of the web player (/x/v2/subtitle/web/view)
//

#include <array>
#include <cstdint>
#include <string_view>
#include <utility>

#include "bilibili/util/subtitle_view.hpp"

namespace bilibili::subtitle {

namespace {

/// Minimal protobuf reader: only what is needed to walk the subtitle reply
class PbReader {
public:
    explicit PbReader(std::string_view data) : data(data) {}

    /// Move to the next field. Returns false at the end of the data or on malformed data
    bool next() {
        if (pos >= data.size()) return false;
        uint64_t key = 0;
        if (!readVarint(key)) return fail();
        field = key >> 3;
        bytes = {};
        value = 0;
        switch (key & 7) {
            case 0:
                return readVarint(value) || fail();
            case 1:
                return take(8) || fail();
            case 2: {
                uint64_t length = 0;
                return (readVarint(length) && take(length)) || fail();
            }
            case 5:
                return take(4) || fail();
            default:
                return fail();
        }
    }

    [[nodiscard]] bool ok() const { return valid; }

    uint64_t field = 0;
    uint64_t value = 0;      // varint fields
    std::string_view bytes;  // length-delimited and fixed size fields

private:
    bool readVarint(uint64_t& out) {
        out = 0;
        for (int shift = 0; shift < 64 && pos < data.size(); shift += 7) {
            auto byte = static_cast<uint8_t>(data[pos++]);
            out |= static_cast<uint64_t>(byte & 0x7f) << shift;
            if (byte < 0x80) return true;
        }
        return false;
    }

    bool take(uint64_t length) {
        if (length > data.size() - pos) return false;
        bytes = data.substr(pos, length);
        pos += length;
        return true;
    }

    bool fail() {
        valid = false;
        return false;
    }

    std::string_view data;
    size_t pos = 0;
    bool valid = true;
};

int hexValue(char c) {
    if (c >= '0' && c <= '9') return c - '0';
    if (c >= 'a' && c <= 'f') return c - 'a' + 10;
    if (c >= 'A' && c <= 'F') return c - 'A' + 10;
    return -1;
}

std::string percentDecode(std::string_view in) {
    std::string out;
    out.reserve(in.size());
    for (size_t i = 0; i < in.size(); i++) {
        if (in[i] == '%' && i + 2 < in.size()) {
            int high = hexValue(in[i + 1]), low = hexValue(in[i + 2]);
            if (high >= 0 && low >= 0) {
                out += static_cast<char>(high * 16 + low);
                i += 2;
                continue;
            }
        }
        out += in[i];
    }
    return out;
}

/// Returns false on malformed data
bool parseItem(std::string_view data, VideoPageSubtitle& item, bool& isAss) {
    PbReader reader(data);
    while (reader.next()) {
        switch (reader.field) {
            case 1:
                if (item.id_str.empty()) item.id_str = std::to_string(reader.value);
                break;
            case 2:
                item.id_str = reader.bytes;
                break;
            case 3:
                item.lan = reader.bytes;
                break;
            case 4:
                item.lan_doc = reader.bytes;
                break;
            case 5:
                item.subtitle_url = reader.bytes;
                break;
            case 13:
                isAss = reader.value == 1;
                break;
            default:
                break;
        }
    }
    return reader.ok();
}

bool startsWith(const std::string& text, const char* prefix) { return text.rfind(prefix, 0) == 0; }

}  // namespace

std::string decodeSubtitleUrl(const std::string& url) {
    static const std::string HOST = "//subtitle.bilibili.com/";
    // {what a decoded path starts with, key}: taken from the web player
    static const std::array<std::pair<std::string, std::string>, 2> KEYS = {{
        {"nP](wOFRvU.+<fjS{jn-!$D|Dz&\",zT`", "=CFxYRn{.y|uVyO$uh&sikph?N.ilF/`bilibili"},
        {"Bn\"q~|albg@]Go~ACgyDvKnd+)_D}^&J?", "Cu~L!xs~f^&r@'vh=q]q{eeng*sEg^kp#Jbilibili"},
    }};

    size_t start = url.find(HOST);
    if (start == std::string::npos) return url;
    start += HOST.size();
    size_t query = url.find('?', start);
    if (query == std::string::npos) return "";

    const std::string hidden = percentDecode(std::string_view(url).substr(start, query - start));
    for (const auto& [prefix, key] : KEYS) {
        std::string path = hidden;
        for (size_t i = 0; i < path.size(); i++) path[i] = static_cast<char>(path[i] ^ key[i % key.size()]);
        if (path.compare(0, prefix.size(), prefix) != 0) continue;
        return "//aisubtitle.hdslb.com" + path.substr(prefix.size()) + url.substr(query);
    }
    return "";
}

bool parseSubtitleView(const std::string& data, VideoPageSubtitleList& list) {
    list.clear();
    PbReader reply(data);
    while (reply.next()) {
        if (reply.field != 1) continue;
        PbReader subtitle(reply.bytes);
        while (subtitle.next()) {
            if (subtitle.field != 3) continue;
            VideoPageSubtitle item;
            bool isAss = false;
            if (!parseItem(subtitle.bytes, item, isAss)) return false;
            item.subtitle_url = parseLink(decodeSubtitleUrl(item.subtitle_url));
            if (isAss || item.subtitle_url.empty()) continue;
            list.emplace_back(std::move(item));
        }
        if (!subtitle.ok()) return false;
    }
    return reply.ok();
}

int findDefaultSubtitle(const VideoPageSubtitleList& list, bool preferEnglish) {
    if (preferEnglish) {
        for (const char* prefix : {"en", "ai-en"}) {
            for (size_t i = 0; i < list.size(); i++) {
                if (startsWith(list[i].lan, prefix)) return static_cast<int>(i);
            }
        }
    }
    if (!list.empty() && !startsWith(list[0].lan, "ai")) return 0;
    return -1;
}

}  // namespace bilibili::subtitle
