
## 1. 构建镜像

确保 build context 里有：

```bash
# 外部提前准备：
#   curl -L \
#     -o pytorch3d-0.7.6-cp310-cp310-linux_x86_64.whl \
#     https://dl.fbaipublicfiles.com/pytorch3d/packaging/wheels/py310_cu121_pyt230/pytorch3d-0.7.6-cp310-cp310-linux_x86_64.whl
pytorch3d-0.7.6-cp310-cp310-linux_x86_64.whl

# 外部提前准备：
#   mkdir -p pytorch_whl
#   python3 -m pip download \
#     --dest pytorch_whl \
#     --index-url https://download.pytorch.org/whl/cu121 \
#     "torch==2.3.0+cu121" \
#     "torchvision==0.18.0+cu121" \
#     "torchaudio==2.3.0+cu121"
pytorch_whl/
```

构建：

```bash
docker build -t rmo_ros:v3 .
```

这个版本不再构建 `holomotion_train`，也不再静默 `|| true`。镜像里会有三个独立环境：

```bash
rmo-env-gvhmr    # video -> SMPL
rmo-env-gmr      # SMPL -> SMPL-X -> GMR robot pkl -> HoloMotion npz
rmo-env-deploy   # ROS2 deploy / ONNX / Unitree SDK2 Python
```

## 2. 启动容器

### 2.1 使用虚拟手柄

宿主机先准备好 VNC/X11 和虚拟手柄。虚拟手柄脚本把 js 设备路径写到 `/tmp/rmo_virtual_xbox_jsdev`。然后：

```bash
JSDEV="$(cat /tmp/rmo_virtual_xbox_jsdev)"
echo "Using $JSDEV"

docker run --rm -it \
  --name rmo_ros \
  --gpus all \
  --net=host \
  --ipc=host \
  --device /dev/dri:/dev/dri \
  --device "$JSDEV:/dev/input/js0" \
  -e DISPLAY=":1145" \
  -e QT_X11_NO_MITSHM=1 \
  -e NVIDIA_VISIBLE_DEVICES=all \
  -e NVIDIA_DRIVER_CAPABILITIES=compute,utility,graphics,display \
  -e __GLX_VENDOR_LIBRARY_NAME=nvidia \
  -e JSDEV="/dev/input/js0" \
  -v /tmp/.X11-unix:/tmp/.X11-unix:rw \
  -v "$HOME/.Xauthority:/root/.Xauthority:ro" \
  -v "$PWD:/workspace" \
  rmo_ros:v3
```

支持 GPU 加速远程桌面的关键参数：

```bash
docker run --rm -it \
  --device /dev/dri:/dev/dri \
  -e __GLX_VENDOR_LIBRARY_NAME=nvidia \
```

### 2.2 使用实体手柄

一定要是 xbox 手柄，否则你需要对 g1 虚拟环境 wrapper 脚本里修改 config 的部分进行一个调整。启动命令和上面一样。

## 3. X11 / OpenGL smoke test

容器内：

```bash
xeyes

glxinfo -B || true
```

成功标准：`xeyes` 弹窗；`glxinfo -B` 应该看到 Vendor 是 `NVIDIA Corporation`。

## 4. unitree_mujoco 最小测试

Terminal A：

```bash
rmo-launch-unitree-mujoco-g1
```

这个 wrapper 会自动把 `unitree_mujoco/simulate/config.yaml` 设置为：

```text
use_joystick: 1
joystick_type: "xbox"
joystick_device: "/dev/input/js0"
joystick_bits: 16
enable_elastic_band: 1
domain_id: 1
interface: "lo"
```

弹力带键盘操作：`7` 上升，`8` 下降，`9` 松开。

Terminal B：

```bash
docker exec -it rmo_ros bash

ros2 topic list | grep -E 'lowstate|lowcmd|secondary_imu|wireless|robot_state|humanoid' || true
ros2 topic hz /lowstate || true
ros2 topic echo /lowstate --once || true
```

成功标准：MuJoCo G1 窗口正常显示，`/lowstate` 有数据。

## 5. 链接运行期资产

你运行 `docker run` 的目录对应容器内的 `/workspace`。先在宿主机准备好运行期资产：

```bash
# /workspace/HoloMotion_v1.2/
hf download HorizonRobotics/HoloMotion_v1.2 --local-dir HoloMotion_v1.2

# /workspace/SMPL_python_v.1.1.0.zip
# https://download.is.tue.mpg.de/download.php?domain=smpl&sfile=SMPL_python_v.1.1.0.zip

# /workspace/models_smplx_v1_1.zip
# https://download.is.tue.mpg.de/download.php?domain=smplx&sfile=models_smplx_v1_1.zip

# /workspace/checkpoints/
pip install gdown
gdown --folder https://drive.google.com/drive/folders/1eebJ13FUEXrKBawHpJroW0sNSxLjh9xD?usp=drive_link

# /workspace/videos/
# 这是读取视频的目录。可以把 sample_video.mp4 放进来，这个动作我验证过是可跟踪的，你也可以下载其他视频

# /workspace/motion_clips/
# 可以等自动创建
```

容器内执行：

```bash
rmo-link-workspace-assets /workspace
```

检查：

```bash
ls -lh /opt/rmo/repos/holomotion/deployment/unitree_g1_ros2_29dof/src/models
find /opt/rmo/repos/holomotion/thirdparties/GVHMR/inputs/checkpoints -maxdepth 3 -type l -print
find /opt/rmo/repos/holomotion/thirdparties/GMR/assets/body_models -maxdepth 3 -type l -print
```

## 6. unitree_mujoco + HoloMotion velocity tracking

Terminal A：

```bash
rmo-launch-unitree-mujoco-g1
```

Terminal B：

```bash
# 重新构建能够把链接好的 workspace 打包进 ROS2 package
cd /opt/rmo/repos/holomotion/deployment/unitree_g1_ros2_29dof
rm -rf build/humanoid_control install/humanoid_control log
colcon build --symlink-install

rmo-env-deploy

cd /opt/rmo/repos/holomotion/deployment/unitree_g1_ros2_29dof
source install/setup.bash

ros2 launch humanoid_control holomotion_29dof_launch.py enable_recording:=false
```

Terminal C：

```bash
ros2 topic list | grep -E 'lowstate|lowcmd|humanoid|policy_mode|robot_state'
ros2 topic hz /lowstate || true
ros2 topic hz /humanoid/action || true
ros2 topic hz /lowcmd || true
ros2 topic echo /policy_mode --once || true
```

手柄/虚拟手柄操作：

```text
t  Start，站起 / MOVE_TO_DEFAULT
g  A，进入 POLICY / velocity tracking
w  前进
x  停止
q/e 转向
i/j/k/l 切换 motion clip
b  motion tracking
y  回 velocity tracking
```

成功标准：HoloMotion launch 不报模型、ONNXRuntime、pyzmq、unitree SDK 错误；`/lowstate` 有输入；`/humanoid/action` 或 `/lowcmd` 有输出。

## 7. 视频生成 HoloMotion motion npz

把视频放入：

```bash
mkdir -p /workspace/videos
ls -lh /workspace/videos
```

执行：

```bash
# 一定要先链接过 workspace！
STATIC_CAMERA=0 \
NUM_CPUS=4 \
RMO_GMR_MIN_AVAILABLE_GB=2 \
rmo-video-to-holomotion-motion /workspace/videos test_run
```

输出位置：

```text
/workspace/motion_pipeline/test_run/00_videos_30fps
/workspace/motion_pipeline/test_run/01_gvhmr_raw
/workspace/motion_pipeline/test_run/02_collected_smpl
/workspace/motion_pipeline/test_run/03_smplx
/workspace/motion_pipeline/test_run/04_gmr_robot
/workspace/motion_pipeline/test_run/05_holomotion_npz
/workspace/motion_pipeline/test_run/debug
/workspace/motion_clips/*.npz
```

检查最终 npz：

```bash
rmo-check-holomotion-npz /workspace/motion_clips
```

成功标准：

```text
ref_dof_pos                 shape [T, 29]
ref_dof_vel                 shape [T, 29]
ref_global_translation      shape [T, num_bodies, 3]
ref_global_rotation_quat    shape [T, num_bodies, 4]
ref_global_velocity         shape [T, num_bodies, 3]
ref_global_angular_velocity shape [T, num_bodies, 3]
```

## 8. unitree_mujoco + HoloMotion motion tracking

Terminal A：

```bash
rmo-launch-unitree-mujoco-g1
```

Terminal B：

```bash
# 重新构建能够把链接好的 workspace 打包进 ROS2 package
cd /opt/rmo/repos/holomotion/deployment/unitree_g1_ros2_29dof
rm -rf build/humanoid_control install/humanoid_control log
colcon build --symlink-install

rmo-env-deploy

source install/setup.bash

ros2 launch humanoid_control holomotion_29dof_launch.py enable_recording:=false
```

启动日志里应该看到 motion clips 被发现并加载。进入 motion mode 后观察：

```bash
ros2 topic echo /policy_mode --once || true
ros2 topic hz /humanoid/action || true
ros2 topic hz /lowcmd || true
```

成功标准：没有 missing `ref_*` key；没有 29DoF mismatch；进入 motion mode 后 `/humanoid/action` 或 `/lowcmd` 持续发布，MuJoCo 里的 G1 不立即数值发散或退出。

## 9. 常用调试命令

查看三个环境：

```bash
conda env list
```

检查 GMR / gmr_to_holomotion 关键 import：

```bash
rmo-env-gmr
python -c "import torch, mujoco, mink, smplx, smpl_sim, open3d; import general_motion_retargeting; from holomotion.src.motion_retargeting.utils.torch_humanoid_batch import HumanoidBatch; print('ok')"
```

检查 GVHMR：

```bash
rmo-env-gvhmr
python -c "import torch, hmr4d, pytorch3d, yacs; print(torch.__version__, torch.version.cuda, torch.cuda.is_available())"
```

检查 deploy：

```bash
rmo-env-deploy
python -c "import zmq, onnxruntime, unitree_sdk2py; print('deploy ok')"
```
