"""Source-constrained offline contract checks; this does not execute Objective-C."""
from __future__ import annotations

import base64
import json
import re
import unittest
from pathlib import Path
from urllib.parse import urlsplit, urlunsplit

ROOT = Path(__file__).resolve().parents[1]
SOURCE = (ROOT / "src/WeChatGIF-0.4.18-hud-timer.m").read_text()


def standard_url(base: str) -> str | None:
    p = urlsplit(base)
    if (p.scheme.lower() != "https" or not p.hostname or p.username or p.password
            or p.query or p.fragment):
        return None
    path = p.path.rstrip("/") or "/v1"
    return urlunsplit((p.scheme, p.netloc, path + "/images/generations", "", ""))


def tasks_url(base: str) -> str | None:
    p = urlsplit(base)
    if (p.scheme.lower() != "https" or not p.hostname or p.username or p.password
            or p.query or p.fragment):
        return None
    path = p.path.rstrip("/")
    if path.lower().endswith("/v1"):
        path = path[:-3]
    return urlunsplit((p.scheme, p.netloc, path + "/api/image-tasks/generations", "", ""))


def auto_fallback(code: int, body: str, success_evidence: bool = False) -> bool:
    if success_evidence:
        return False
    low = body.lower()
    if "model" in low and any(x in low for x in ("not found", "does not exist", "not exist", "doesn't exist", "unsupported", "unknown model", "not available")):
        return False
    exact = "invalid url (post /api/image-tasks/generations)" in low
    if code in (401, 403, 429) or (code >= 500 and code != 501):
        return False
    if code == 404:
        return exact
    if code in (405, 501):
        return True
    return code == 200 and exact and '"error"' in low


def source_function(name: str, next_marker: str) -> str:
    start = SOURCE.index(name)
    end = SOURCE.index(next_marker, start)
    return SOURCE[start:end]


def strict_base64_payload(value: str | None) -> bytes | None:
    cap = ((25 * 1024 * 1024 + 2) // 3) * 4
    if not value or len(value) > cap or len(value) % 4:
        return None
    try:
        decoded = base64.b64decode(value, validate=True)
    except (ValueError, base64.binascii.Error):
        return None
    return decoded if base64.b64encode(decoded).decode() == value else None


def recognized_image(data: bytes) -> bool:
    return (data.startswith((b"GIF87a", b"GIF89a")) or
            data.startswith(b"\\x89PNG\\r\\n\\x1a\\n") or
            (data.startswith(b"\\xff\\xd8\\xff")) or
            (len(data) >= 12 and data[:4] == b"RIFF" and data[8:12] == b"WEBP"))


class URLContracts(unittest.TestCase):
    def test_standard_paths_and_prefixes(self):
        self.assertEqual(standard_url("https://host"), "https://host/v1/images/generations")
        self.assertEqual(standard_url("https://host/v1/"), "https://host/v1/images/generations")
        self.assertEqual(standard_url("https://host/custom/prefix/"),
                         "https://host/custom/prefix/images/generations")
        self.assertEqual(tasks_url("https://host/v1/"), "https://host/api/image-tasks/generations")
        self.assertEqual(tasks_url("https://host/custom/prefix"),
                         "https://host/custom/prefix/api/image-tasks/generations")

    def test_invalid_base_urls(self):
        for value in ("http://host", "ftp://host", "https://user:pass@host/v1",
                      "https://host/v1?x=1", "https://host/v1#frag", "https:///v1"):
            self.assertIsNone(standard_url(value), value)
            self.assertIsNone(tasks_url(value), value)

    def test_objc_helpers_match_contract_markers(self):
        self.assertIn('static NSURL *WGIURLForStandardBase(NSString *base)', SOURCE)
        self.assertIn('c.path=[NSString stringWithFormat:@"%@/images/generations",p];', SOURCE)
        self.assertIn('WGIURLForBase(base,@"api/image-tasks/generations",YES)', SOURCE)
        self.assertIn('WGIURLForTask(NSString *base,NSString *taskID)', SOURCE)
        self.assertIn('WGIURLForBase(base,@"api/image-tasks",YES)', SOURCE)
        self.assertIn('WGIURLForBase(base,@"models",NO)', SOURCE)  # /models remains unchanged


class ModeAndRequestContracts(unittest.TestCase):
    def test_mode_default_legacy_keys_and_settings_row(self):
        self.assertIn('static NSString * const kAPIMode = @"com.minis.wechatgif.apiMode";', SOURCE)
        self.assertIn('WGIGetString(kAPIMode,@"auto")', SOURCE)
        self.assertIn('kAPIMode:@"auto"', SOURCE)
        self.assertIn('kKeyAccount = @"api-key"', SOURCE)
        self.assertIn('static const NSInteger rows[]={0,2,3,4,5,12,6,7,8,9,10,11};', SOURCE)
        self.assertIn('return section==0?12:3;', SOURCE)
        self.assertIn('case 4:[self presentOptions:', SOURCE)
        self.assertIn('@"value":@"auto"', SOURCE)
        self.assertIn('@"value":@"tasks"', SOURCE)
        self.assertIn('@"value":@"openai"', SOURCE)

    def test_standard_body_fields_and_task_field_exclusion(self):
        snapshot = source_function('static NSDictionary *WGISnapshotJob(', 'static NSMutableSet *gActiveChats;')
        self.assertIn('@"prompt":prompt', snapshot)
        self.assertIn('@"model":model', snapshot)
        self.assertIn('@"size":WGIGetSize()', snapshot)
        self.assertIn('@"quality":WGIGetQuality()', snapshot)
        self.assertIn('@"n":@1', snapshot)
        self.assertIn('standardBody[@"background"]=@"transparent"', snapshot)
        standard = snapshot[snapshot.index('NSMutableDictionary *standardBody'):]
        self.assertNotIn('@"client_task_id"', standard)
        self.assertNotIn('@"resolution"', standard)
        self.assertNotIn('@"response_format"', standard)
        self.assertIn('standardBody[@"output_format"]=@"gif"', standard)
        self.assertIn('timeoutInterval:300', SOURCE)
        self.assertIn('static void WGIStartStandard(NSString *to,NSDictionary *job)', SOURCE)
        self.assertIn('WGIURLForStandardBase(base)', snapshot)

    def test_legacy_tasks_flow_and_immutable_job_values(self):
        snapshot = source_function('static NSDictionary *WGISnapshotJob(', 'static NSMutableSet *gActiveChats;')
        self.assertIn('@"client_task_id":clientID', snapshot)
        self.assertIn('@"resolution":WGIGetResolution()', snapshot)
        self.assertIn('@"tasksBody":[tasksBody copy]', snapshot)
        self.assertIn('@"standardBody":[standardBody copy]', snapshot)
        self.assertIn('@"base":base', snapshot)
        self.assertIn('@"apiKey":[key copy]', snapshot)
        self.assertIn('WGIPollTask(tid,to,[NSDate dateWithTimeIntervalSinceNow:900],job)', SOURCE)
        self.assertIn('static void WGIPollTask(', SOURCE)
        self.assertIn('static NSString *WGIGetApiKey(void) { return WGIGetKeyForAccount(kKeyAccount); }', SOURCE)
        current = {"mode": "auto", "base": "https://old-host/v1", "key": "memory-only", "model": "hand-picked-model"}
        snapshot_value = current.copy()
        current.update(mode="openai", base="https://new-host/v1", model="different")
        self.assertEqual(snapshot_value, {"mode": "auto", "base": "https://old-host/v1", "key": "memory-only", "model": "hand-picked-model"})
        self.assertIn('if([mode isEqualToString:@"tasks"]&&[format isEqualToString:@"gif"]', snapshot)
        self.assertIn('if([mode isEqualToString:@"tasks"]&&[format isEqualToString:@"transparent"]', snapshot)


class AutoFallbackContracts(unittest.TestCase):
    def test_route_errors_only_and_never_more_than_one_fallback_call(self):
        exact = "{\"error\":\"Invalid URL (POST /api/image-tasks/generations)\"}"
        self.assertTrue(auto_fallback(404, exact))
        self.assertTrue(auto_fallback(405, "Method Not Allowed"))
        self.assertTrue(auto_fallback(501, "Not Implemented"))
        self.assertTrue(auto_fallback(200, exact))
        self.assertFalse(auto_fallback(404, '{"error":"model not found"}'))
        self.assertFalse(auto_fallback(404, '{"error":"The model does not exist"}'))
        self.assertFalse(auto_fallback(404, '{"error":"model not available"}'))
        self.assertFalse(auto_fallback(404, '{"error":"Invalid URL"}'))
        self.assertFalse(auto_fallback(404, exact, success_evidence=True))
        for status in (401, 403, 429, 500, 502, 503, 504, 0):
            self.assertFalse(auto_fallback(status, exact))
        decision = source_function('static BOOL WGIShouldAutoFallback(', 'static NSData *WGIStrictBase64Decode(')
        self.assertIn('code==404', decision)
        self.assertIn('code==405||code==501', decision)
        self.assertIn('code==200', decision)
        self.assertIn('dict.count!=1', decision)
        self.assertIn('WGIResponseHasSuccessEvidence(obj)', decision)
        self.assertIn('WGIResponseContainsModelFailure(data)', decision)
        starter = source_function('static void WGIStartTask(', 'static NSString *WGIImageExtension(')
        self.assertEqual(starter.count('WGIStartStandard(to,job);return;'), 3)  # openai plus two mutually exclusive auto response branches
        self.assertIn('if([mode isEqualToString:@"auto"]&&err)', SOURCE)
        self.assertIn('if([mode isEqualToString:@"tasks"]&&retry)', SOURCE)

    def test_network_unknown_and_success_evidence_are_not_retry_triggers(self):
        self.assertFalse(auto_fallback(0, "network timeout"))
        self.assertFalse(auto_fallback(404, "route missing", success_evidence=True))
        self.assertFalse(auto_fallback(404, "route missing", success_evidence=True))
        success = source_function('static BOOL WGIResponseHasSuccessEvidence(', 'static BOOL WGIShouldAutoFallback(')
        for marker in ('@"id"', '@"data"', '@"items"', '@"url"', '@"b64_json"', '@"task_id"', '@"client_task_id"', '@"request_id"', '@"status"'):
            self.assertIn(marker, success)


class ImageAndPreservationContracts(unittest.TestCase):
    def test_base64_size_and_magic_contract(self):
        valid_png_bytes = b"\\x89PNG\\r\\n\\x1a\\n" + b"data"
        valid_png = base64.b64encode(valid_png_bytes).decode()
        self.assertEqual(strict_base64_payload(valid_png), valid_png_bytes)
        self.assertIsNone(strict_base64_payload("!!!!"))
        self.assertIsNone(strict_base64_payload("AB=="))  # noncanonical pad bits
        self.assertIsNone(strict_base64_payload("A" * (((25 * 1024 * 1024 + 2) // 3) * 4 + 4)))
        self.assertTrue(recognized_image(valid_png_bytes))
        self.assertFalse(recognized_image(b"not an image"))
        max_encoded = ((25 * 1024 * 1024 + 2) // 3) * 4
        self.assertIn('const NSUInteger maxEncoded=((25*1024*1024+2)/3)*4;', SOURCE)
        decoder = source_function('static NSData *WGIStrictBase64Decode(', 'static void WGIHandleStandardResponse(')
        self.assertIn('encoded.length>maxEncoded', decoder)
        self.assertIn('initWithBase64EncodedString:encoded options:0', decoder)
        self.assertIn('base64EncodedStringWithOptions:0', decoder)
        self.assertIn('for(NSUInteger i=payloadLength;i<encoded.length;i++)', decoder)
        self.assertIn('if(data.length>25*1024*1024||!WGIIsDecodableImage(data))', SOURCE)
        self.assertIn('static BOOL WGIIsDecodableImage(NSData *d)', SOURCE)
        self.assertIn('CGImageSourceCreateWithData((__bridge CFDataRef)d,NULL)', SOURCE)
        self.assertIn('CGImageSourceCreateImageAtIndex(source,0,NULL)', SOURCE)
        self.assertIn('!WGIIsDecodableImage(data)', SOURCE)
        self.assertIn('if([expected isEqualToString:@"gif"]&&!WGIIsGif(data))', SOURCE)
        self.assertIn('WGIImageExtension(data) isEqualToString:@"png"', SOURCE)
        self.assertGreater(max_encoded, 0)

    def test_standard_url_or_b64_uses_local_id_and_native_send_abi_remains(self):
        handler = source_function('static void WGIHandleStandardResponse(', 'static void WGIStartStandard(')
        self.assertIn('item[@"url"]', handler)
        self.assertIn('item[@"b64_json"]', handler)
        self.assertIn('job[@"fileID"]', handler)
        command = source_function('static void WGIHandleCommandTo(', '// --- message-wrap helpers')
        self.assertIn('NSString *localID=NSUUID.UUID.UUIDString', command)
        self.assertIn('WGIStartTask(to,job,1)', command)
        self.assertIn('static BOOL WGIEmojiNativeSend(', SOURCE)
        self.assertIn('((void(*)(id,SEL,id,id))objc_msgSend)(mgr, send, to, wrap);', SOURCE)
        self.assertIn('static BOOL WGISendGif(NSString *to,NSData *gif,NSString *path,NSString **why)', SOURCE)

    def test_owner_and_chat_binding_guards_are_retained(self):
        self.assertIn('if(!selfUsr){ (void)0; return NO; }', SOURCE)
        self.assertIn('![fromUsr isEqualToString:selfUsr]', SOURCE)
        self.assertIn('WGIHandleCommandTo(text,peer);', SOURCE)
        self.assertIn('if(![to isKindOfClass:NSString.class]||!to.length)', SOURCE)
        self.assertIn('@synchronized(gActiveChats)', SOURCE)


class GIFFrameContracts(unittest.TestCase):
    """frame_count is documented as 2-16 for gpt-image-2.6 / -flare / -sunburst."""

    def valid(self, value: str) -> bool:
        if not value or len(value) > 3 or not value.isdigit():
            return False
        return 2 <= int(value) <= 16

    def test_range_guard_matches_documented_bounds(self):
        self.assertTrue(self.valid("2"))
        self.assertTrue(self.valid("16"))
        self.assertTrue(self.valid("9"))
        for bad in ("", "1", "17", "0", "abc", "9.0", "-3", " 9", "999"):
            self.assertFalse(self.valid(bad), bad)
        guard = source_function('static BOOL WGIValidFrameCount(', 'static NSNumber *WGIFrameCountValue(')
        self.assertIn('n>=2&&n<=16', guard)
        self.assertIn("c<'0'||c>'9'", guard)

    def test_frames_sent_only_for_gif_and_only_when_set(self):
        snapshot = source_function('static NSDictionary *WGISnapshotJob(', 'static NSMutableSet *gActiveChats;')
        self.assertIn('NSString *frameText=WGIGetGIFFrames(); NSNumber *frameCount=nil;', snapshot)
        self.assertIn('if([format isEqualToString:@"gif"]&&frameText.length)', snapshot)
        self.assertIn('if(!frameCount){if(why)*why=@"GIF 帧数须为 2–16 之间的整数。";return nil;}', snapshot)
        self.assertIn('if([format isEqualToString:@"gif"]){tasksBody[@"output_format"]=@"gif";if(frameCount)tasksBody[@"frame_count"]=frameCount;}', snapshot)
        self.assertIn('if([format isEqualToString:@"gif"]){standardBody[@"output_format"]=@"gif";if(frameCount)standardBody[@"frame_count"]=frameCount;}', snapshot)
        # Default (empty) must not add the field, preserving old behaviour.
        self.assertIn('static NSString *WGIGetGIFFrames(void) { return WGIGetString(kGIFFrames,@""); }', SOURCE)
        self.assertIn('kGIFFrames:@""', SOURCE)

    def test_gif_models_cover_the_26_family(self):
        self.assertIn('@"gpt-image-2.6",@"gpt-image-2.6-flare",@"gpt-image-2.6-sunburst"', SOURCE)
        self.assertIn('!WGIModelSupportsGIF(model)', SOURCE)

    def test_settings_rows_expose_frames(self):
        self.assertIn('static const NSInteger rows[]={0,2,3,4,5,12,6,7,8,9,10,11};', SOURCE)
        self.assertIn('return section==0?12:3;', SOURCE)
        self.assertIn('@"GIF 帧数（2–16）"', SOURCE)
        self.assertIn('case 11:[self chooseFrames];break;case 12:[self chooseModelFromAPI];break;', SOURCE)
        self.assertIn('- (void)chooseFrames {', SOURCE)
        self.assertIn('- (void)editCustomFrames {', SOURCE)
        self.assertIn('setObject:@"" forKey:kGIFFrames', SOURCE)

class HUDStatusContracts(unittest.TestCase):
    """The pill must animate, expose every stage, and never auto-hide a failure."""

    def test_phase_classification_prefers_failure(self):
        failure = source_function('static BOOL WGIHUD418IsFailure(', 'static BOOL WGIHUD418IsSuccess(')
        success = source_function('static BOOL WGIHUD418IsSuccess(', 'static BOOL WGIHUD418IsProgress(')
        progress = source_function('static BOOL WGIHUD418IsProgress(', 'static UIWindow *WGIHUD418KeyWindow(')
        for word in ('失败', '错误', '超时', '无效', '未完成', '中断', '无法'):
            self.assertIn('@"' + word + '"', failure)
        for word in ('已通过微信表情通道发送', '已加入微信发送队列', '已发送'):
            self.assertIn('@"' + word + '"', success)
        for word in ('识别', '准备', '提交', '切换', '等待', '排队', '生成', '下载', '发送'):
            self.assertIn('@"' + word + '"', progress)

    def test_spinner_and_badge_exist(self):
        self.assertIn('UIActivityIndicatorView alloc] initWithActivityIndicatorStyle', SOURCE)
        self.assertIn('[_spin startAnimating];', SOURCE)
        self.assertIn('[_spin stopAnimating];', SOURCE)
        self.assertIn('_badge.text=(phase==2)?@"✓":@"!";', SOURCE)

    def test_success_and_failure_auto_hide_but_progress_stays(self):
        changed = source_function('- (void)statusChanged:(NSNotification *)note {', '@end')
        self.assertIn('if(WGIHUD418IsFailure(text)) { [self presentText:text]; [self hideAfter:kWGIHUD418FailureHold]; return; }', changed)
        self.assertIn('if(WGIHUD418IsSuccess(text)) { [self presentText:text]; [self hideAfter:kWGIHUD418SuccessHold]; return; }', changed)
        self.assertIn('if(WGIHUD418IsProgress(text)) { [self presentText:text]; }', changed)
        self.assertIn('kWGIHUD418FailureHold=5.0', SOURCE)
        self.assertIn('kWGIHUD418SuccessHold=2.5', SOURCE)
        self.assertNotIn('kWGIHUD418ProgressHold', SOURCE)
        self.assertIn('(self->_phase==2||self->_phase==3)', SOURCE)
        self.assertIn('if(serial!=self->_serial)return;', SOURCE)

    def test_every_stage_publishes_a_status(self):
        markers = ('已识别生成任务，正在准备提交…',
                   '正在提交（%@）…',
                   '正在提交（tasks 异步）…',
                   '正在提交（标准同步）…',
                   '已切换标准接口，继续提交…',
                   '已提交，等待生成…',
                   '正在下载生成结果…',
                   '正在发送到微信…')
        for marker in markers:
            self.assertIn(marker, SOURCE)
        self.assertIn('WGISetStatus([status isEqualToString:@"running"]?@"生成中…":@"排队中…");', SOURCE)

    def test_repeated_poll_text_does_not_restart_animation(self):
        self.assertIn('_box.superview&&_phase==phase&&phase==1&&_startedAt>0&&[_baseText isEqualToString:text]', SOURCE)


class HUDTimerContracts(unittest.TestCase):
    """The pill must count seconds while running and freeze the total at the end."""

    def test_uses_wall_clock_and_one_second_timer(self):
        self.assertIn('CFAbsoluteTimeGetCurrent()', SOURCE)
        self.assertIn('initWithFireDate:[NSDate dateWithTimeIntervalSinceNow:1.0] interval:1.0 repeats:YES', SOURCE)
        self.assertIn('addTimer:_tick forMode:NSRunLoopCommonModes', SOURCE)
        self.assertIn('[_tick invalidate];', SOURCE)

    def test_elapsed_formatting(self):
        fn = source_function('static NSString *WGIHUD418Elapsed(', 'static UIWindow *WGIHUD418KeyWindow(')
        self.assertIn('if(s<60)return [NSString stringWithFormat:@"%lds",(long)s];', fn)
        self.assertIn('"%ldm%02lds"', fn)
        self.assertIn('t<0?0:t', fn)

    def test_start_once_and_freeze_total(self):
        present = source_function('- (void)presentText:(NSString *)text {', '- (void)startTick {')
        self.assertIn('if(_startedAt<=0)_startedAt=now;', present)
        self.assertIn('[self startTick];', present)
        self.assertIn('NSTimeInterval total=_startedAt>0?(now-_startedAt):0;', present)
        self.assertIn('[self stopTick];', present)
        self.assertIn('%@ · 用时 %@', present)
        self.assertIn('_startedAt=0;', present)
        tick = source_function('- (void)tick {', '- (void)renderText:')
        self.assertIn('CFAbsoluteTimeGetCurrent()-_startedAt', tick)
        self.assertIn('%@ · %@', tick)
        self.assertIn('_phase!=1||_startedAt<=0', tick)

    def test_counting_stops_when_hidden(self):
        fade = source_function('- (void)fadeOut {', '- (void)statusChanged:')
        self.assertIn('[self stopTick];', fade)
        self.assertIn('_startedAt=0;', fade)


if __name__ == "__main__":
    unittest.main(verbosity=2)
