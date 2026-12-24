# AudioSplitEngine

这个目录来自 [AudioSplit](https://github.com/Ramch16/AudioSplit)（作者 Ramch16，MIT 许可，见同目录 `LICENSE`），
取自提交 `d69134c`。它负责接住某个 App 的声音并送到指定设备。

和原版的区别：

- 只取了引擎，没有带界面、存盘和局域网遥控；`AudioSplitShared` 里用到的几个类型并进了本模块。
- `RouteEngine` 打开了 `kAudioAggregateDeviceTapAutoStartKey`，并新增 `cycleCount`、`playingAppBundleIDs`、`rearm()`。
- `TapController` 用 `.muted` 代替 `.mutedWhenTapped`。后者要等通道开始读才关掉原来的出口，
  音乐开头会从 Mac 喇叭漏一下；在 macOS 27 上实测，偶尔还会一直关不掉，两边同时响。
- 内部标识的前缀改成了 `app.onlymusic`。
