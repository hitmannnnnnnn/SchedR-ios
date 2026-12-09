import Foundation
import WebKit

/// 对照上游PddAntiContent移植，使用本机WebKit运行其两份JS源码。
/// 不修改UA、设备标识或navigator，不使用过期校验参数，不记录生成值。
@MainActor
final class PddSignature {
    private var webView: WKWebView?

    func generate() async throws -> String {
        let config = URLSessionConfiguration.ephemeral
        config.timeoutIntervalForRequest = 15
        let session = URLSession(configuration: config)
        defer { session.invalidateAndCancel() }
        let (data, response) = try await session.data(from: URL(string: "https://api.pinduoduo.com/api/server/_stm")!)
        guard let http = response as? HTTPURLResponse, http.statusCode == 200,
              let object = try JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            throw ExpressFailure.message("拼多多未返回有效服务端时间")
        }
        return try await generate(serverTime: ExpressParser.text(object["server_time"]))
    }

    /// 参数出口供离线验证算法，生产入口始终先取得平台时间。
    func generate(serverTime: String) async throws -> String {
        guard let time = Int64(serverTime), time > 0 else { throw ExpressFailure.message("拼多多服务端时间无效") }
        if webView == nil {
            guard let root = Bundle.main.resourceURL?.appendingPathComponent("express"),
                  let shim = try? String(contentsOf: root.appendingPathComponent("module_8oxB.js"), encoding: .utf8),
                  let module = try? String(contentsOf: root.appendingPathComponent("module_fbeZ.js"), encoding: .utf8) else {
                throw ExpressFailure.message("安装包缺少拼多多查询资源")
            }
            let source = module.trimmingCharacters(in: .whitespacesAndNewlines)
            let expression = source.hasPrefix("fbeZ:") ? String(source.dropFirst(5)) : source
            let script = """
            var registry={};
            function req(key){
              if(registry[key]) return registry[key].exports;
              var mod=registry[key]={i:key,l:false,exports:{}};
              if(key==='8oxB'){new Function('e','t',\(try Self.quote(shim)))(mod.exports,mod);}
              else {new Function('return ('+\(try Self.quote(expression)) +');')()(mod,mod.exports,req);}
              mod.l=true;return mod.exports;
            }
            window.__ready=true;
            window.startAnti=function(serverTime){
              window.__ac=null;window.__failed=false;
              try {new (req('fbeZ'))({serverTime:String(serverTime)}).messagePackSync()
                .then(function(v){window.__ac=String(v)},function(){window.__failed=true});}
              catch(_){window.__failed=true;}
            };
            """
            let configuration = WKWebViewConfiguration()
            configuration.websiteDataStore = .nonPersistent()
            let view = WKWebView(frame: .zero, configuration: configuration)
            webView = view
            view.loadHTMLString("<html><body><script>\(script)</script></body></html>", baseURL: URL(string: "https://mdkd.pinduoduo.com/weixin/package")!)
        }
        guard let view = webView else { throw ExpressFailure.message("拼多多校验引擎初始化失败") }
        for attempt in 0..<100 {
            try Task.checkCancellation()
            if (try? await view.evaluateJavaScript("window.__ready === true")) as? Bool == true { break }
            if attempt == 99 { webView = nil; throw ExpressFailure.message("拼多多校验引擎加载超时") }
            try await Task.sleep(for: .milliseconds(150))
        }
        _ = try await view.evaluateJavaScript("(window.startAnti(\(try Self.quote(String(time)))), true)")
        for _ in 0..<100 {
            try Task.checkCancellation()
            let value = try await view.evaluateJavaScript("({value:window.__ac,failed:window.__failed})")
            if let result = value as? [String: Any] {
                if result["failed"] as? Bool == true { throw ExpressFailure.message("拼多多请求校验参数生成失败") }
                if let signature = result["value"] as? String, signature.count > 50 { return signature }
            }
            try await Task.sleep(for: .milliseconds(150))
        }
        throw ExpressFailure.message("拼多多请求校验参数生成超时")
    }
    private static func quote(_ text: String) throws -> String {
        String(data: try JSONSerialization.data(withJSONObject: text, options: [.fragmentsAllowed, .withoutEscapingSlashes]), encoding: .utf8)!
            .replacingOccurrences(of: "</script", with: "<\\/script")
    }
}
