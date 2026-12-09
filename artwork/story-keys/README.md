# 伙伴故事补绘

`beats/` 保存 27 部故事的姿势图、顺序、头部校准和支撑点。`joint-tracks.json` 保存其中 26 部的手脚与道具轨迹。横向 100 个坐标单位等于一格画布的宽度，纵向采用相同比例。按铃单独使用 `samples/foreman-contact-corrections.png` 的高分辨率拆层和 `scripts/story_motion/bell_rig.py` 的关节、触铃与回弹时间表。

用独立虚拟环境安装 `scripts/story_motion/requirements.txt` 后，在项目根目录运行：

```sh
python scripts/compile-partner-stories.py --evidence /absolute/path/to/evidence --video
```

`--video` 需要 ffmpeg，输出一圈 5 秒的预览。每部采样 120 次，映射到 240 个播放节拍。将道具拆层、关键姿势、局部关节运动以及短促的道具效果合成为透明画面。默认正式导出先暂存并检查 27 个完整图集、12 个人物首行图和播放清单，再交换资源目录。`--output-dir` 可指定候选目录，`--clips` 可选择故事。证据目录保存每部的 24 张分镜取样和磁盘校验结果。

校验会解码实际 WebP，核对可见画面数、首尾、播放时长、透明边缘和人物首行。素材回归覆盖按铃的二次冲击、巡场的单个交通锥、回车键的固定底座及杯扣闪光。`head-annotations.json` 保存 56 格历史补绘的头高、锚点、原件 SHA-256 及修补轮廓。`encode-partner-motion.py` 与 `prop_motion.py` 用于旧资产。

素材工具验证：

```sh
python Tests/PartnerStoryCalibrationTests.py
```

上述命令在安装了素材工具依赖的隔离虚拟环境执行，覆盖 56 格实际源 alpha 的变换边界、解剖头高、支撑点、无效构图拒绝、道具去重及损坏落盘资源拒绝。
