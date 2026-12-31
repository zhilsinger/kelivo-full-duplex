/// Provider/relay quota notices captured from device evidence and existing
/// notice tests. Shared by title/summary/suggestion/display tests.
library;

/// Notice text as shown in the device drawer/header XML (markdown bold).
const String seanAiQuotaNoticeMarkdown =
    '**你的 Sean AI 免费体验次数用完啦～刚才的对话已保留**\n\n'
    '- 立刻续聊（每天仅 ¥2.27 起 · 月卡立减 ¥30）：\n'
    'DeepSeek / Gemini 无限月卡 ¥68（立减 ¥15），微信/支付宝 30 秒回\n'
    'Kelivo 接着聊: https://go.toter.me/buy?from=kelivo\n'
    '- 先看续聊方案 / 领每日免费额度：https://go.toter.me/kelivo?from=kelivo';

/// Plain-text variant used as a reply body.
const String seanAiQuotaNotice =
    '你的 Sean AI 免费体验次数用完啦～刚才的对话已保留\n\n'
    '• 立刻续聊（每天仅 ¥2.27 起 · 月卡立减 ¥30）：\n'
    'DeepSeek / Gemini 无限月卡 ¥68（立减 ¥15），微信/支付宝 30 秒回\n'
    'Kelivo 接着聊: https://go.toter.me/buy?from=kelivo';

/// Truncated header-only copy of the same notice (links dropped).
const String seanAiQuotaNoticeHeader = '**你的 Sean AI 免费体验次数用完啦～刚才的对话已保留**';

/// English account quota notice.
const String englishQuotaNotice =
    'Your free trial quota has been used up. Upgrade your plan at '
    'https://example.com/upgrade to continue chatting.';

/// A valid, short model-generated title that mentions quotas as a topic.
const String validQuotaTopicTitle = '这个接口的免费额度是每天 1000 次。';
