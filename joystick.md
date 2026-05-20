# 虚拟手柄  
  
有。更稳的路线是：**不用把实体手柄插服务器，也不 patch HoloMotion；在远程服务器宿主机用 uinput 创建一个虚拟 Xbox 手柄，然后把这个 /dev/input/js0 映射进容器**。  
这正好顺着 Unitree 官方路径走：unitree_mujoco 的 C++ simulator 配置本来就支持 use_joystick: 1、joystick_type: "xbox"、joystick_device: "/dev/input/js0"，并且 Xbox 映射里 A/B/Y/Start、左右摇杆、D-pad 的编号都写死了。(++[GitHub](https://github.com/unitreerobotics/unitree_mujoco)++) HoloMotion 29DoF 文档的控制流也是 Start 站起、A 进 velocity tracking、B 进 motion tracking、Y 返回、摇杆控制速度、D-pad 选 clip。(++[GitHub](https://github.com/HorizonRobotics/HoloMotion/blob/master/docs/realworld_deployment.md)++) 你自己的 RUN.md 里也已经预留了真实手柄方案：额外挂 --device /dev/input/js0:/dev/input/js0。  
现成开源参考有两个：iosonofabio/virtual_gamepad 是 MIT 的 Linux 虚拟 Xbox 手柄脚本，README 明确说 load uinput后运行脚本，它会 emulates an Xbox controller。(++[GitHub](https://github.com/iosonofabio/virtual_gamepad)++) GrantEdwards/uinput-joystick-demo 也说明 uinput 创建设备后会出现在 /dev/input/jsN，并推荐用 jstest 验证。(++[GitHub](https://github.com/GrantEdwards/uinput-joystick-demo)++) 下面我给的是把这个思路直接裁剪成 **Unitree/HoloMotion 用的键盘→虚拟 Xbox 手柄脚本**。  
  
## 推荐的一次性方案：宿主机创建虚拟手柄，容器只读 /dev/input/js0  
这比“容器内创建虚拟手柄”更稳，因为 /dev/uinput 是宿主机 kernel 功能，直接在宿主机创建 /dev/input/jsN，容器只拿现成 joystick 设备即可。  
## Host Terminal A：在远程服务器宿主机运行虚拟 Xbox 手柄  
注意：这是在 **宿主机** 跑，不是在容器里跑。  
```
sudo modprobe uinput
sudo modprobe joydev

sudo apt-get update
sudo apt-get install -y python3-evdev joystick

sudo tee /usr/local/bin/rmo_virtual_xbox >/dev/null <<'PY'
#!/usr/bin/env python3
import os
import sys
import time
import glob
import termios
import tty
import select
from pathlib import Path

from evdev import UInput, AbsInfo, ecodes as e

NAME = "RMO Virtual Xbox 360 Controller"
STATE_FILE = "/tmp/rmo_virtual_xbox_jsdev"

ABS_MIN = -32767
ABS_MAX = 32767
PULSE_SEC = 0.25

BTN_SELECT = getattr(e, "BTN_SELECT", 314)
BTN_START = getattr(e, "BTN_START", 315)

AXES = {
    e.ABS_X: 0,       # js axis 0: LX
    e.ABS_Y: 0,       # js axis 1: LY
    e.ABS_Z: 0,       # js axis 2: LT
    e.ABS_RX: 0,      # js axis 3: RX
    e.ABS_RY: 0,      # js axis 4: RY
    e.ABS_RZ: 0,      # js axis 5: RT
    e.ABS_HAT0X: 0,   # js axis 6: D-pad X
    e.ABS_HAT0Y: 0,   # js axis 7: D-pad Y
}

BUTTONS = [
    e.BTN_A,      # js button 0: A
    e.BTN_B,      # js button 1: B
    e.BTN_X,      # js button 2: X
    e.BTN_Y,      # js button 3: Y
    e.BTN_TL,     # js button 4: LB / L1
    e.BTN_TR,     # js button 5: RB / R1
    BTN_SELECT,   # js button 6: SELECT
    BTN_START,    # js button 7: START
]

caps = {
    e.EV_KEY: BUTTONS,
    e.EV_ABS: [
        (e.ABS_X, AbsInfo(0, ABS_MIN, ABS_MAX, 0, 0, 0)),
        (e.ABS_Y, AbsInfo(0, ABS_MIN, ABS_MAX, 0, 0, 0)),
        (e.ABS_Z, AbsInfo(0, ABS_MIN, ABS_MAX, 0, 0, 0)),
        (e.ABS_RX, AbsInfo(0, ABS_MIN, ABS_MAX, 0, 0, 0)),
        (e.ABS_RY, AbsInfo(0, ABS_MIN, ABS_MAX, 0, 0, 0)),
        (e.ABS_RZ, AbsInfo(0, ABS_MIN, ABS_MAX, 0, 0, 0)),
        (e.ABS_HAT0X, AbsInfo(0, ABS_MIN, ABS_MAX, 0, 0, 0)),
        (e.ABS_HAT0Y, AbsInfo(0, ABS_MIN, ABS_MAX, 0, 0, 0)),
    ],
}

def clamp(v: int) -> int:
    return max(ABS_MIN, min(ABS_MAX, int(v)))

def find_jsdev() -> str:
    for _ in range(50):
        for js in sorted(glob.glob("/dev/input/js*")):
            name_path = f"/sys/class/input/{os.path.basename(js)}/device/name"
            try:
                if Path(name_path).read_text().strip() == NAME:
                    return js
            except FileNotFoundError:
                pass
        time.sleep(0.1)
    return ""

def help_text() -> str:
    return """
RMO keyboard -> virtual Xbox controller

HoloMotion / Unitree controls:
  t        START      stand up / ZERO_TORQUE -> MOVE_TO_DEFAULT
  g        A          enter POLICY / velocity tracking
  b        B          enter motion tracking
  y        Y          back to velocity tracking

Velocity:
  w/s      left stick Y      forward/backward
  a/d      left stick X      strafe left/right
  q/e      right stick X     yaw left/right
  x/space  zero all sticks

D-pad:
  i/k      D-pad up/down
  j/l      D-pad left/right

Danger:
  z        LB / L1     zero torque
  p        SELECT      emergency stop

Other:
  h        help
  Ctrl-C   quit

Keep this terminal open. If this script exits, the virtual /dev/input/js* disappears.
"""

def emit_axis(ui, code, value):
    AXES[code] = clamp(value)
    ui.write(e.EV_ABS, code, AXES[code])

def pulse_button(ui, code):
    ui.write(e.EV_KEY, code, 1)
    ui.syn()
    time.sleep(PULSE_SEC)
    ui.write(e.EV_KEY, code, 0)
    ui.syn()

def pulse_hat(ui, axis_code, value):
    emit_axis(ui, axis_code, value)
    ui.syn()
    time.sleep(PULSE_SEC)
    emit_axis(ui, axis_code, 0)
    ui.syn()

def zero_all(ui):
    for code in AXES:
        emit_axis(ui, code, 0)
    ui.syn()

with UInput(
    caps,
    name=NAME,
    vendor=0x045e,
    product=0x028e,
    version=0x0110,
    bustype=e.BUS_USB,
) as ui:
    time.sleep(0.5)
    jsdev = find_jsdev()
    if not jsdev:
        print("[ERR] virtual joystick created, but /dev/input/js* was not found.", file=sys.stderr)
        print("      Try: sudo modprobe joydev", file=sys.stderr)
        sys.exit(1)

    Path(STATE_FILE).write_text(jsdev + "\n")
    zero_all(ui)

    print(f"[OK] virtual Xbox controller: {jsdev}")
    print(f"[OK] wrote joystick path to: {STATE_FILE}")
    print(help_text(), flush=True)

    old = termios.tcgetattr(sys.stdin)
    try:
        tty.setcbreak(sys.stdin.fileno())

        while True:
            if select.select([sys.stdin], [], [], 0.02)[0]:
                c = sys.stdin.read(1)

                if c == "\x03":
                    break

                if c == "h":
                    print(help_text(), flush=True)

                elif c == "t":
                    print("[button] START", flush=True)
                    pulse_button(ui, BTN_START)

                elif c == "g":
                    print("[button] A", flush=True)
                    pulse_button(ui, e.BTN_A)

                elif c == "b":
                    print("[button] B", flush=True)
                    pulse_button(ui, e.BTN_B)

                elif c == "y":
                    print("[button] Y", flush=True)
                    pulse_button(ui, e.BTN_Y)

                elif c == "z":
                    print("[DANGER] LB / L1", flush=True)
                    pulse_button(ui, e.BTN_TL)

                elif c == "p":
                    print("[DANGER] SELECT", flush=True)
                    pulse_button(ui, BTN_SELECT)

                elif c == "i":
                    print("[dpad] up", flush=True)
                    pulse_hat(ui, e.ABS_HAT0Y, ABS_MIN)

                elif c == "k":
                    print("[dpad] down", flush=True)
                    pulse_hat(ui, e.ABS_HAT0Y, ABS_MAX)

                elif c == "j":
                    print("[dpad] left", flush=True)
                    pulse_hat(ui, e.ABS_HAT0X, ABS_MIN)

                elif c == "l":
                    print("[dpad] right", flush=True)
                    pulse_hat(ui, e.ABS_HAT0X, ABS_MAX)

                elif c == "w":
                    print("[stick] forward", flush=True)
                    emit_axis(ui, e.ABS_Y, ABS_MIN)
                    ui.syn()

                elif c == "s":
                    print("[stick] backward", flush=True)
                    emit_axis(ui, e.ABS_Y, ABS_MAX)
                    ui.syn()

                elif c == "a":
                    print("[stick] strafe left", flush=True)
                    emit_axis(ui, e.ABS_X, ABS_MIN)
                    ui.syn()

                elif c == "d":
                    print("[stick] strafe right", flush=True)
                    emit_axis(ui, e.ABS_X, ABS_MAX)
                    ui.syn()

                elif c == "q":
                    print("[stick] yaw left", flush=True)
                    emit_axis(ui, e.ABS_RX, ABS_MIN)
                    ui.syn()

                elif c == "e":
                    print("[stick] yaw right", flush=True)
                    emit_axis(ui, e.ABS_RX, ABS_MAX)
                    ui.syn()

                elif c in ("x", " "):
                    print("[stick] zero", flush=True)
                    zero_all(ui)

    finally:
        termios.tcsetattr(sys.stdin, termios.TCSADRAIN, old)
        zero_all(ui)
        try:
            Path(STATE_FILE).unlink()
        except FileNotFoundError:
            pass
PY

sudo chmod +x /usr/local/bin/rmo_virtual_xbox

sudo /usr/local/bin/rmo_virtual_xbox

```
这个 terminal 会显示类似：  
```
[OK] virtual Xbox controller: /dev/input/js0
[OK] wrote joystick path to: /tmp/rmo_virtual_xbox_jsdev

```
保持这个 terminal 不要关。你通过 SSH 按 t/g/w/x/...，输入会直接注入远程服务器的虚拟手柄，不需要实体手柄。  
  
## Host Terminal B：用这个虚拟手柄启动容器  
如果你现在容器已经在跑，**需要重启一次容器**，因为 Docker 运行后不能可靠地临时加 --device。这不是 patch/rebuild，只是把虚拟 /dev/input/js* 映射进去。  
```
JSDEV="$(cat /tmp/rmo_virtual_xbox_jsdev)"
echo "Using $JSDEV"

docker run --rm -it \
  --name rmo_ros \
  --gpus all \
  --net=host \
  --ipc=host \
  --device "$JSDEV:/dev/input/js0" \
  -e DISPLAY=":1145" \
  -e QT_X11_NO_MITSHM=1 \
  -e NVIDIA_DRIVER_CAPABILITIES=compute,utility,graphics,display \
  -v /tmp/.X11-unix:/tmp/.X11-unix:rw \
  -v "$HOME/.Xauthority:/root/.Xauthority:ro" \
  -v "$PWD/workspace:/workspace" \
  rmo_ros:v2

```
如果你是 devcontainer，同理把 runArgs 里加一条固定映射。只要 Host Terminal A 打印出来的是 /dev/input/js0，就加：  
```
"--device", "/dev/input/js0:/dev/input/js0"

```
  
## 容器内：改 unitree_mujoco 配置为 Xbox joystick  
容器里执行：  
```
source /opt/rmo/ros_env.bash

cd /opt/rmo/repos/unitree_mujoco/simulate

python3 - <<'PY'
from pathlib import Path
import re

p = Path("config.yaml")
s = p.read_text()

def set_yaml_scalar(src: str, key: str, value: str) -> str:
    pat = rf"^(\s*{re.escape(key)}\s*:\s*).*$"
    if re.search(pat, src, flags=re.M):
        return re.sub(pat, rf"\g<1>{value}", src, flags=re.M)
    return src.rstrip() + f"\n{key}: {value}\n"

s = set_yaml_scalar(s, "use_joystick", "1")
s = set_yaml_scalar(s, "joystick_type", '"xbox"')
s = set_yaml_scalar(s, "joystick_device", '"/dev/input/js0"')
s = set_yaml_scalar(s, "joystick_bits", "16")
s = set_yaml_scalar(s, "enable_elastic_band", "1")
s = set_yaml_scalar(s, "domain_id", "1")
s = set_yaml_scalar(s, "interface", '"lo"')

p.write_text(s)
print(p.read_text())
PY

```
可选验证：  
```
apt-get update && apt-get install -y joystick || true
jstest /dev/input/js0

```
在 Host Terminal A 里按 g，jstest 应该看到 button 0 闪一下；按 t，button 7 闪一下；按 w，axis 1 变化；按 x，轴归零。  
  
## 正常启动链路  
## 容器 Terminal A：MuJoCo  
```
source /opt/rmo/ros_env.bash

cd /opt/rmo/repos/unitree_mujoco/simulate/build

./unitree_mujoco -i 1 -n lo -r g1 -s scene_29dof.xml

```
## 容器 Terminal B：HoloMotion  
```
source /opt/rmo/holomotion_conda_env.bash

cd /opt/rmo/repos/holomotion/deployment/unitree_g1_ros2_29dof
source install/setup.bash

ros2 launch humanoid_control holomotion_29dof_launch.py enable_recording:=false

```
## Host Terminal A：操作  
```
t    Start，站起 / 进入 MOVE_TO_DEFAULT
等稳定
g    A，进入 POLICY / velocity tracking
w    前进
x    停止
q/e  转向
b    motion tracking
y    回 velocity tracking

```
  
## 为什么这比继续 patch 稳  
这个方案只有一个非官方组件：**Linux 虚拟 Xbox 手柄**。但它走的是标准 uinput -> /dev/input/jsN -> unitree_mujoco joystick bridge -> wireless_controller -> HoloMotion。  
你不再依赖 HoloMotion C++/Python 文件结构，不需要改 HoloMotion，不需要 colcon build HoloMotion，也不会出现 “regex 找不到某个 set 函数” 这种问题。  
唯一的边界检查就是：  
```
jstest /dev/input/js0

```
只要 jstest 能看到按键和轴，unitree_mujoco 就能按官方 Xbox mapping 读到它。Unitree README 也明确说非标准手柄的 button/axis ID 可以用 jstest 确认。(++[GitHub](https://github.com/unitreerobotics/unitree_mujoco)++)  
