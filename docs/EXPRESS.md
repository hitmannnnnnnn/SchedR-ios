# 快递取件移植说明

## 来源与范围

上游：[MaShangQu-APP](https://github.com/njpemo/MaShangQu-APP)，基线提交f24fa4bf7022865aa1b2b8829a7f5ffd5bcaf4b5。用户明确要求淘宝/菜鸟、拼多多、京东、顺丰，不接如意邻里。SwiftUI重写界面，Foundation请求与系统WebKit执行协议；既有教务CPython架构保持。没有新增SPM、CocoaPods、数据库或服务端。

PddAdapter、TaobaoAdapter、JdAdapter、SfMimpClient用于请求及响应字段对照；两份拼多多JS资源来自上游assets/pdd，以系统WebKit运行。版权许可随App放入express/LICENSE-MaShangQu.txt。上游LICENSE为MIT，README另写禁止商用，存在表述差异，保留其声明。未移植上游调试日志、更新服务、YYB微信授权服务、伪装微信客户端UA或设备标识。

## 当前实现

- 首页及发现页新增快递取件，四平台切换。官方HTTPS页面登录，用户自己完成短信、扫码或安全验证，点完成登录后检查Cookie名称，再以真实查询确定是否可用。Cookie存在不等于已验证登录成功。
- 各平台使用独立非持久WebView和临时URLSession；登录Cookie及本机WebKit实际UA只保存Keychain，不进入JSON备份、诊断和源码。查询保持真实登录浏览器环境，不伪装其他客户端。退出清除当前平台凭据。电脑浏览器登录态不迁移进IPA，真机首次需要重新登录。
- 淘宝MTOP签名、网关token重试一次、身份码。包裹查询移植上游queryMultiStationPackages及分页，缺结构或重复分页失败，不伪装为空。尚未从本次浏览器抓到该旧接口，网站实际queryMultiSitePkgs不能视作等价。
- 拼多多每个请求重新取服务端时间、用移植JS生成anti-content；拒绝取时失败后伪造时间回退。WebKit保留真实UA/navigator。快递助手完整分页与驿站源串行合并，任一源失败明确失败，不悄悄交付部分数据。
- 京东使用官方网页登录Cookie，调用上游generateIdentityCode；上游本身未实现京东收件列表接口。京东页提供“京东我的订单”及京东物流官网入口，网页需要时自行登录或验证。未移植微信小程序身份模拟登录。
- 顺丰使用官方MIMP网页登录Cookie及上游公开网页签名，查询身份码和校园待取列表。success=true但缺包裹数组仍报结构异常，不沿用上游缺obj当空表的宽松处理。
- 身份码由系统Code128生成，数字在条码下方居中；四平台用横向分段选择。当前展示平台前台每60秒自动重新查询身份码，自动刷新不重拉包裹，保留手动整页刷新。请求执行中不叠加新请求，完成后再检查到期；失败自动重试也间隔60秒。进入后台或离开页面隐藏码并隔离在途返回，回前台立即查询。60秒是本App刷新/保守展示窗口，并非服务端有效期；离线不展示旧码。
- 点击身份码进入全屏，内容旋转为沿设备长边的横屏展示，不改变全App竖屏锁定；条码与其下方居中数字一同放大，有刷新和关闭按钮。放大时继续使用同一查询状态和自动刷新，失败明确显示错误，不留旧码。

## 证据与验收边界

2026-12-09用户授权网页登录后的菜鸟getIdentityMessage两次HTTP200、SUCCESS，响应303字符，真实字段data.data.identityCode/accountName/phone；网页显示条码。Tests/Fixtures/express_taobao_identity_redacted.json仅保留该真实响应结构，个人值全部替换为中文占位符、删除traceId及额外信息。占位符不能用作真实身份码。网站queryMultiSitePkgs返回空站点数组、页面暂无待取包裹，不证明旧接口兼容。

其他解析单测使用明确标记的合成结构；WebKit算法测试使用合成时钟，仅证明JS可执行，不证明平台接受。四平台真机登录、接口风控、非空包裹和驿站实际扫码仍需用户验收。浏览器工具禁止进入的页面没有通过其他浏览器工具或客户端绕过访问；移植代码交付用户独立测试，未宣称取得受限页面数据。

最终业务370f3aa：iOS run 48219700415成功，759项测试、3项跳过、0失败，Python通过；IPA run 48219710189成功。2.1.65(221)两包已核对源码、JS资源、许可证、66个真机扩展及0个模拟器扩展，详见HANDOVER.md。

横条、自动刷新和横屏放大版a3ccde1：iOS run 48224634905成功，760项测试、3项跳过、0失败，Python通过；IPA run 48224635051成功。2.1.66(222)两包已完成上述产物核对，横屏交互及真实平台的每分钟更新待真机验收。


## 运单查询与取件记录

- 快递取件页新增“查物流”，无登录也可打开。支持输入运单号、扫面单条码或点已有包裹进入，扫描只接受合理长度的字母数字串，拒绝网址、掩码和不完整输入。
- 按完整运单号匹配当前页面会话里已加载的各平台包裹。记录仅在内存保留，重新登录、退出、刷新对应平台时清掉旧记录。可在查物流页单独刷新当前平台包裹；未匹配仅代表已加载记录没有该单。顺丰校园列表未返回运单号，仍在原取件列表显示。
- 多多快递助手的配送状态单列，驿站结果带完整取件码时优先采用。掩码不当成有效取件码，合并同一运单避免重复展示。查包裹与身份码刷新仍各有错误提示。
- 物流轨迹通过所选承运商官网查看。点击后复制运单号并打开网页，用户自行粘贴和完成官网验证。快递平台 Cookie、身份码和取件码不交给承运商网页。未引入第三方聚合商、付费 API 或猜测的私有接口。
- 官网入口覆盖[顺丰](https://www.sf-express.com/mobile/cn/sc/dynamic_functions/waybill/search)、[京东物流](https://www.jdl.com/orderSearch/)、[中通](https://www.zto.com/)、[圆通](https://www.yto.net.cn/ytoExpress/waybill/search/)、[申通](https://www.sto.cn/h5)、[韵达](https://web.yundaex.com/infoInquiry?cid=0&nav_id=262)、[中国邮政 EMS](https://www.ems.com.cn/qps/yjcx/)、[极兔](https://www.jtexpress.com.cn/)和[德邦](https://www.deppon.com/)。京东、邮政、极兔的地址依据官方指引或公开索引，本轮没有真实运单供逐站实测。应用内自动拉取九家承运商轨迹及京东账号收件列表仍缺授权接口。
