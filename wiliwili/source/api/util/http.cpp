//
// Created by fang on 2022/5/1.
//

#include "bilibili/util/http.hpp"

#include <unordered_set>

#include "bilibili/api.h"

namespace bilibili {

std::string HTTP::getEncodedCookie(const cpr::Cookies& cookies) {
    std::stringstream stream;
    for (auto it = cookies.begin(); it != cookies.end(); ++it) {
        const cpr::Cookie& item = *it;
        stream << item.GetName() << "=" << item.GetValue();
        if (std::next(it) != cookies.end()) stream << "; ";
    }
    return stream.str();
}

void HTTP::signParameters(cpr::Parameters& parameters) {
    parameters.Add({{"appkey", BILIBILI_APP_KEY},
                    {"build", BILIBILI_BUILD},
                    {"ts", std::to_string(wiliwili::getUnixTime() * 1000)}});
    std::vector<std::string> kv;
    pystring::split(parameters.GetContent(cpr::CurlHolder()), kv, "&");
    std::sort(kv.begin(), kv.end());
    parameters.Add({{"sign", websocketpp::md5::md5_hash_hex(pystring::join("&", kv) + BILIBILI_APP_SECRET)}});
}

void HTTP::requestTranslation(std::string& url, cpr::Parameters& parameters) {
    if (!TRANSLATE_TITLES) return;

    static const std::unordered_set<std::string> endpoints = {
        Api::Detail,       Api::DetailAll,           Api::SeasonDetail,
        Api::SeasonRCMD,   Api::Recommend,           Api::HotsAll,
        Api::HotsWeekly,   Api::HotsHistory,         Api::HotsRank,
        Api::HotsRankPGC,  Api::Bangumi,             Api::Cinema,
        Api::PGCIndex,     Api::Search,              Api::HistoryVideo,
        Api::WatchLater,   Api::CollectionVideoList, Api::UserUGCSeasonVideoList,
        Api::DynamicVideo, Api::UserUploadedVideo,   Api::UserDynamicVideo,
        Api::DynamicArticle, Api::DynamicDetail,
    };
    const size_t query = url.find('?');
    if (endpoints.count(url.substr(0, query)) == 0) return;

    static const std::string key   = "x-bili-locale-json";
    static const std::string value = R"({"c_locale":{"language":"en"},"always_translate":true})";
    if (query == std::string::npos) {
        parameters.Add({key, value});
    } else {
        // cpr would start a second query string
        url += "&" + key + "=" + cpr::util::urlEncode(value);
    }
}

void HTTP::useTranslatedTitles(nlohmann::json& json) {
    if (json.is_object()) {
        for (const auto& [translated, original] :
             {std::pair{"translated_title", "title"}, std::pair{"translated_part", "part"}}) {
            auto from = json.find(translated);
            auto to   = json.find(original);
            if (from == json.end() || to == json.end() || !from->is_string() || !to->is_string()) continue;
            const auto& text = from->get_ref<const std::string&>();
            // Search results mark the keyword in a title that is translated already
            if (text.empty() || to->get_ref<const std::string&>().find("<em") != std::string::npos) continue;
            *to = text;
        }
    }
    if (json.is_structured()) {
        for (auto& item : json) useTranslatedTitles(item);
    }
}

};  // namespace bilibili