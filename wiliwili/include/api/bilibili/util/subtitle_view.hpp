//
// Subtitle list of the web player (/x/v2/subtitle/web/view)
//

#pragma once

#include <string>

#include "bilibili/result/video_detail_result.h"

namespace bilibili::subtitle {

/**
 * Decode the protobuf reply (SubtitleViewReply) of /x/v2/subtitle/web/view.
 * Tracks the app cannot show (ASS format, link that cannot be decoded) are left out.
 * @return false when the data is not a valid reply, e.g. a JSON error document
 */
bool parseSubtitleView(const std::string& data, VideoPageSubtitleList& list);

/**
 * The endpoint hides the path of a track in a link to subtitle.bilibili.com.
 * @return the link of the subtitle file, the same link when it is not hidden,
 *         or an empty string when it cannot be decoded
 */
std::string decodeSubtitleUrl(const std::string& url);

/**
 * The track to turn on when a video starts.
 * With preferEnglish: an English track made by a person, then an English AI track.
 * Otherwise the first track, unless it is an AI track.
 * @return index of the track, or -1 for none
 */
int findDefaultSubtitle(const VideoPageSubtitleList& list, bool preferEnglish);

}  // namespace bilibili::subtitle
