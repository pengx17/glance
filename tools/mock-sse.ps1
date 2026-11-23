param([int]$Port = 18080, [int]$Requests = 3)
# A stand-in for an OpenAI-compatible chat completions endpoint that answers as a stream (server-sent events), piece by
# piece, on http://127.0.0.1:<Port>/v1: for testing how Glance shows a model's answer as it comes, with no key and no
# model. Its words are fixed and say they are a test.
$ErrorActionPreference = 'Stop'
$l = New-Object System.Net.HttpListener
$l.Prefixes.Add("http://127.0.0.1:$Port/")
$l.Start()
"mock-sse: listening on $Port"
$pieces = @("【测试流】", "这段文字", "来自本机", "的模拟服务，", "按片段逐个", "送达：", "卡片随着", "文字到来", "逐行长高，", "不会等到", "全部结束", "才显示。")
for ($n = 0; $n -lt $Requests; $n++) {
  $c = $l.GetContext()
  $body = (New-Object IO.StreamReader($c.Request.InputStream)).ReadToEnd()
  "mock-sse: $($c.Request.HttpMethod) $($c.Request.Url.AbsolutePath) stream=$($body -match '"stream":true')"
  $r = $c.Response
  $r.ContentType = "text/event-stream; charset=utf-8"
  $r.SendChunked = $true
  $o = $r.OutputStream
  foreach ($p in $pieces) {
    $j = '{"choices":[{"index":0,"delta":{"content":' + (ConvertTo-Json $p -Compress) + '}}]}'
    $b = [Text.Encoding]::UTF8.GetBytes("data: $j`n`n")
    $o.Write($b, 0, $b.Length)
    $o.Flush()
    Start-Sleep -Milliseconds 120
  }
  $b = [Text.Encoding]::UTF8.GetBytes("data: [DONE]`n`n")
  $o.Write($b, 0, $b.Length)
  $o.Close()
}
$l.Stop()
