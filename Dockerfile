FROM docker.1ms.run/nvidia/cuda:12.2.2-cudnn8-devel-ubuntu22.04

SHELL ["/bin/bash", "-lc"]

ENV DEBIAN_FRONTEND=noninteractive
ENV TZ=Asia/Shanghai
ENV LANG=en_US.UTF-8
ENV LC_ALL=en_US.UTF-8
ENV ROS_DISTRO=humble
ENV RMW_IMPLEMENTATION=rmw_cyclonedds_cpp
ENV HF_ENDPOINT=https://hf-mirror.com
ENV HF_HUB_DISABLE_XET=1
ENV PIP_INDEX_URL=https://pypi.tuna.tsinghua.edu.cn/simple
ENV PIP_TRUSTED_HOST=pypi.tuna.tsinghua.edu.cn
ENV NVIDIA_VISIBLE_DEVICES=all
ENV NVIDIA_DRIVER_CAPABILITIES=compute,utility,graphics,display
ENV QT_X11_NO_MITSHM=1
ENV WORKSPACE=/workspace
ENV ROBOT_REPOS=/opt/rmo/repos

# 目的：切换 Ubuntu apt 到阿里云，并彻底解决 tzdata / locale 交互问题。
RUN set -eux; \
    sed -i \
      -e 's|http://archive.ubuntu.com/ubuntu/|https://mirrors.aliyun.com/ubuntu/|g' \
      -e 's|http://security.ubuntu.com/ubuntu/|https://mirrors.aliyun.com/ubuntu/|g' \
      /etc/apt/sources.list; \
    apt-get update; \
    apt-get install -y --no-install-recommends \
      tzdata locales ca-certificates curl wget gnupg2 lsb-release software-properties-common; \
    ln -snf /usr/share/zoneinfo/${TZ} /etc/localtime; \
    echo "${TZ}" > /etc/timezone; \
    dpkg-reconfigure -f noninteractive tzdata; \
    locale-gen en_US.UTF-8; \
    update-locale LANG=en_US.UTF-8 LC_ALL=en_US.UTF-8

# 目的：添加 ROS2 Humble 源；ROS source 镜像走 USTC，ros.key 走 ghfast。
RUN set -eux; \
    add-apt-repository universe; \
    curl -sSL https://ghfast.top/https://raw.githubusercontent.com/ros/rosdistro/master/ros.key \
      -o /usr/share/keyrings/ros-archive-keyring.gpg; \
    echo "deb [arch=$(dpkg --print-architecture) signed-by=/usr/share/keyrings/ros-archive-keyring.gpg] http://mirrors.ustc.edu.cn/ros2/ubuntu $(. /etc/os-release && echo ${UBUNTU_CODENAME}) main" \
      > /etc/apt/sources.list.d/ros2.list; \
    apt-get update

# 目的：安装运行和编译所需的最小系统依赖：ROS2、CycloneDDS、Unitree/MuJoCo C++ 依赖、X11 工具。
# 注意：python3-empy 必须装在系统 Python 下，ROS2 rosidl build 会 import em。
RUN set -eux; \
    apt-get install -y --no-install-recommends \
      git git-lfs \
      build-essential cmake ninja-build pkg-config \
      python3 python3-dev python3-pip python3-venv python3-empy \
      python3-colcon-common-extensions python3-rosdep python3-vcstool \
      ros-humble-ros-base \
      ros-humble-rmw-cyclonedds-cpp \
      ros-humble-rosidl-generator-dds-idl \
      ros-humble-ros2bag \
      ros-humble-rosbag2 \
      ros-humble-rosbag2-storage-mcap \
      libyaml-cpp-dev libspdlog-dev libboost-all-dev libeigen3-dev libfmt-dev libglfw3-dev \
      x11-apps xauth mesa-utils \
      libgl1 libgl1-mesa-dri libegl1 libglvnd0 libglx0 \
      libx11-6 libxext6 libxrender1 libxi6 libxrandr2 libxxf86vm1 \
      libxcursor1 libxinerama1 libxkbcommon-x11-0 \
      iproute2 net-tools iputils-ping; \
    git lfs install --system; \
    python3 -m pip config set global.index-url "${PIP_INDEX_URL}"; \
    python3 -m pip config set global.trusted-host "${PIP_TRUSTED_HOST}"

# 目的：GitHub clone / submodule 统一走 ghfast；必须是 system config，必须用 --add，避免覆盖已有 insteadOf。
RUN set -eux; \
    git config --system --add url."https://ghfast.top/https://github.com/".insteadOf "https://github.com/"; \
    git config --system --add url."https://ghfast.top/https://github.com/".insteadOf "http://github.com/"; \
    git config --system --add url."https://ghfast.top/https://github.com/".insteadOf "git@github.com:"; \
    git config --system --add url."https://ghfast.top/https://github.com/".insteadOf "ssh://git@github.com/"; \
    git config --system --get-regexp '^url\..*\.insteadof$'

# 目的：预装 CycloneDDS C 库，避免 unitree_sdk2_python 安装时报找不到 cyclonedds。
RUN set -eux; \
    git clone --depth=1 --branch 0.10.2 https://github.com/eclipse-cyclonedds/cyclonedds.git /tmp/cyclonedds; \
    cmake -S /tmp/cyclonedds -B /tmp/cyclonedds/build \
      -DCMAKE_INSTALL_PREFIX=/root/cyclonedds/install \
      -DBUILD_EXAMPLES=OFF \
      -DBUILD_TESTING=OFF; \
    cmake --build /tmp/cyclonedds/build -j"$(nproc)"; \
    cmake --install /tmp/cyclonedds/build; \
    rm -rf /tmp/cyclonedds

ENV CYCLONEDDS_HOME=/root/cyclonedds/install
ENV CMAKE_PREFIX_PATH=/root/cyclonedds/install:/opt/unitree_robotics
ENV LD_LIBRARY_PATH=/root/cyclonedds/install/lib:/opt/unitree_robotics/lib:/usr/local/cuda/lib64

# 目的：统一放置所有项目源码到 /opt/rmo/repos，避免 /workspace bind mount 覆盖源码。
RUN set -eux; \
    mkdir -p /opt/rmo/repos /opt/rmo/build /opt/rmo/references /workspace; \
    printf '%s\n' \
      'HoloMotion=https://github.com/HorizonRobotics/HoloMotion.git' \
      'unitree_mujoco=https://github.com/unitreerobotics/unitree_mujoco.git' \
      'unitree_sdk2=https://github.com/unitreerobotics/unitree_sdk2.git' \
      'unitree_ros2=https://github.com/unitreerobotics/unitree_ros2.git' \
      'unitree_sdk2_python=https://github.com/unitreerobotics/unitree_sdk2_python.git' \
      'HoloMotion_models=https://huggingface.co/HorizonRobotics/HoloMotion_v1.2' \
      > /opt/rmo/references/repos.txt; \
    cd /opt/rmo/repos; \
    git clone --depth=1 https://github.com/unitreerobotics/unitree_sdk2.git; \
    git clone --depth=1 https://github.com/unitreerobotics/unitree_ros2.git; \
    git clone --depth=1 https://github.com/unitreerobotics/unitree_sdk2_python.git; \
    git clone --depth=1 https://github.com/unitreerobotics/unitree_mujoco.git; \
    git clone --depth=1 https://github.com/HorizonRobotics/HoloMotion.git holomotion; \
    ln -sfn /opt/rmo/repos/unitree_ros2 /root/unitree_ros2; \
    ln -sfn /opt/rmo/repos/unitree_sdk2_python /root/unitree_sdk2_python

# 目的：安装 unitree_sdk2 到官方推荐路径 /opt/unitree_robotics。
RUN set -eux; \
    cd /opt/rmo/repos/unitree_sdk2; \
    cmake -S . -B build \
      -DCMAKE_INSTALL_PREFIX=/opt/unitree_robotics \
      -DBUILD_EXAMPLES=OFF; \
    cmake --build build -j"$(nproc)"; \
    cmake --install build

# 目的：编译 unitree_ros2 的 ROS2 Humble workspace，并修正 setup 脚本里的旧 ROS 路径。
# 注意：ROS2 setup.bash 不是 nounset-safe，所以这里用 set -ex，不用 set -eux。
# 注意：此处必须使用系统 Python，不允许 conda base 污染 PATH。
RUN set -ex; \
    sed -i 's|/opt/ros/foxy|/opt/ros/humble|g' /opt/rmo/repos/unitree_ros2/setup*.sh || true; \
    sed -i 's|ros-foxy|ros-humble|g' /opt/rmo/repos/unitree_ros2/setup*.sh || true; \
    cd /opt/rmo/repos/unitree_ros2/cyclonedds_ws; \
    source /opt/ros/humble/setup.bash; \
    which python3; \
    python3 -c 'import sys; print(sys.executable); import em; print("empy ok")'; \
    colcon build --symlink-install

# 目的：下载 MuJoCo 3.3.6，并编译 unitree_mujoco C++ simulator。
RUN set -eux; \
    mkdir -p /root/.mujoco; \
    wget -O /tmp/mujoco-3.3.6-linux-x86_64.tar.gz \
      https://ghfast.top/https://github.com/google-deepmind/mujoco/releases/download/3.3.6/mujoco-3.3.6-linux-x86_64.tar.gz; \
    tar -xzf /tmp/mujoco-3.3.6-linux-x86_64.tar.gz -C /root/.mujoco; \
    rm -f /tmp/mujoco-3.3.6-linux-x86_64.tar.gz; \
    cd /opt/rmo/repos/unitree_mujoco/simulate; \
    ln -sfn /root/.mujoco/mujoco-3.3.6 mujoco; \
    cmake -S . -B build; \
    cmake --build build -j"$(nproc)"

# 目的：安装 Miniconda；不把 conda 加入全局 PATH，避免污染 ROS2 / colcon build 的系统 Python。
RUN set -eux; \
    wget -O /tmp/miniconda.sh https://mirrors.tuna.tsinghua.edu.cn/anaconda/miniconda/Miniconda3-latest-Linux-x86_64.sh; \
    bash /tmp/miniconda.sh -b -p /root/miniconda3; \
    rm -f /tmp/miniconda.sh; \
    /root/miniconda3/bin/conda config --set auto_activate_base false; \
    /root/miniconda3/bin/conda clean -afy

# 目的：Conda 走国内镜像，覆盖 defaults / conda-forge / pytorch / nvidia。
RUN set -eux; \
    printf '%s\n' \
      'show_channel_urls: true' \
      'channels:' \
      '  - defaults' \
      'default_channels:' \
      '  - https://mirrors.tuna.tsinghua.edu.cn/anaconda/pkgs/main' \
      '  - https://mirrors.tuna.tsinghua.edu.cn/anaconda/pkgs/r' \
      '  - https://mirrors.tuna.tsinghua.edu.cn/anaconda/pkgs/msys2' \
      'custom_channels:' \
      '  conda-forge: https://mirrors.tuna.tsinghua.edu.cn/anaconda/cloud' \
      '  pytorch: https://mirrors.tuna.tsinghua.edu.cn/anaconda/cloud' \
      '  nvidia: https://mirrors.cernet.edu.cn/anaconda-extra/cloud' \
      > /root/.condarc

# 目的：创建 HoloMotion deploy conda 环境，并安装 unitree_sdk2_python。
# 注意：所有 conda 调用使用绝对路径，不把 conda 放进全局 PATH。
RUN set -eux; \
    cd /opt/rmo/repos/holomotion; \
    sed -i \
      -e 's|-r environments/requirements_deploy.txt|-r requirements_deploy.txt|g' \
      -e 's|environments/requirements_deploy.txt|requirements_deploy.txt|g' \
      environments/environment_deploy.yaml; \
    /root/miniconda3/bin/conda env create -f environments/environment_deploy.yaml; \
    /root/miniconda3/bin/conda run -n holomotion_deploy pip install -U huggingface_hub; \
    /root/miniconda3/bin/conda run -n holomotion_deploy pip install -e /opt/rmo/repos/unitree_sdk2_python

# 目的：运行期从 /workspace 链接 HoloMotion v1.2 模型；build 期只准备空目录。
# 注意：这里不再 COPY HoloMotion_v1.2，也不再 COPY motion_clips，避免把大模型/视频/动作数据塞进 build context。
# 注意：HoloMotion ROS2 workspace 先用空 src/models / src/motion_data 编译一次；运行容器后再执行：
#   rmo-link-workspace-assets /workspace
RUN set -eux; \
    cd /opt/rmo/repos/holomotion/deployment/unitree_g1_ros2_29dof; \
    mkdir -p src/models src/motion_data; \
    rm -rf src/models/velocity_tracking_model src/models/motion_tracking_model; \
    printf '%s\n' \
      '# Runtime model directories are intentionally empty at image build time.' \
      '# Run: rmo-link-workspace-assets /workspace' \
      > src/models/README.runtime_assets.txt; \
    printf '%s\n' \
      '# Runtime motion clips are intentionally empty at image build time.' \
      '# Run: rmo-link-workspace-assets /workspace' \
      '# Then put final HoloMotion .npz clips under /workspace/motion_clips.' \
      > src/motion_data/README.runtime_assets.txt

# 目的：给离线视频处理补系统依赖；不影响 ROS2 deploy 主链路。
RUN set -eux; \
    apt-get update; \
    apt-get install -y --no-install-recommends \
      ffmpeg \
      unzip \
      libosmesa6 \
      libosmesa6-dev \
      libglib2.0-0 \
      libsm6 \
      libxrender1 \
      libxext6

# 目的：只初始化离线视频处理当前必需的 HoloMotion submodules。
# 注意：
#   1. 不配置 huggingface.co -> hf-mirror.com 的 git insteadOf。
#   2. 不初始化 thirdparties/HoloMotion_assets，避免 HuggingFace / LFS / Xet 拉取。
#   3. 不使用 --recursive，避免 GVHMR 继续拉 third-party/DPVO。
#   4. 暂时不跑训练，所以不拉 SMPLSim / joints2smpl / omomo_release / HoloMotion_assets 等训练或数据资产。
RUN set -eux; \
    cd /opt/rmo/repos/holomotion; \
    git submodule sync -- \
      thirdparties/GMR \
      thirdparties/smplx \
      thirdparties/GVHMR; \
    git -c submodule.recurse=false submodule update --init --depth=1 -- \
      thirdparties/GMR \
      thirdparties/smplx \
      thirdparties/GVHMR; \
    test ! -e thirdparties/HoloMotion_assets/.git || { echo "Unexpected HoloMotion_assets checkout"; exit 1; }; \
    test ! -e thirdparties/GVHMR/third-party/DPVO/.git || { echo "Unexpected GVHMR DPVO checkout"; exit 1; }; \
    printf '\n[OK] initialized selected submodules only:\n'; \
    git submodule status -- \
      thirdparties/GMR \
      thirdparties/smplx \
      thirdparties/GVHMR; \
    printf '\n[OK] intentionally skipped:\n'; \
    printf '  - thirdparties/HoloMotion_assets  # HuggingFace/Xet asset repo\n'; \
    printf '  - thirdparties/GVHMR/third-party/DPVO  # nested GVHMR submodule\n'; \
    printf '  - thirdparties/SMPLSim / joints2smpl / omomo_release  # training/data extras\n'

# 目的：把本地 PyTorch3D wheel 放进镜像，避免 GVHMR requirements 访问 dl.fbaipublicfiles.com。
# 从这一行开始替换到 Dockerfile 结尾；前面层不动，避免重跑 cache。
# 外部提前准备：
#   curl -L \
#     -o pytorch3d-0.7.6-cp310-cp310-linux_x86_64.whl \
#     https://dl.fbaipublicfiles.com/pytorch3d/packaging/wheels/py310_cu121_pyt230/pytorch3d-0.7.6-cp310-cp310-linux_x86_64.whl
COPY pytorch3d-0.7.6-cp310-cp310-linux_x86_64.whl /opt/rmo/wheelhouse/pytorch3d/pytorch3d-0.7.6-cp310-cp310-linux_x86_64.whl

# 目的：把本地 PyTorch / torchvision / torchaudio 及其 CUDA 依赖 wheel 放进镜像。
# 注意：gvhmr 和 gmr 两个 Python 3.10 环境都会复用这些 wheel。
# 外部提前准备：
#   mkdir -p pytorch_whl
#   python3 -m pip download \
#     --dest pytorch_whl \
#     --index-url https://download.pytorch.org/whl/cu121 \
#     "torch==2.3.0+cu121" \
#     "torchvision==0.18.0+cu121" \
#     "torchaudio==2.3.0+cu121"
COPY pytorch_whl/ /opt/rmo/wheelhouse/pytorch/

# 目的：gmr_to_holomotion 不是纯 GMR；它会 import HoloMotion 的 HumanoidBatch，HumanoidBatch 依赖 smpl_sim、open3d、lxml、easydict。
# 因此前面已经 init 的 GMR/GVHMR/smplx 不够，这里只额外 init SMPLSim，不创建 holomotion_train。
RUN set -eux; \
    cd /opt/rmo/repos/holomotion; \
    git submodule sync -- thirdparties/SMPLSim; \
    git -c submodule.recurse=false submodule update --init --depth=1 -- thirdparties/SMPLSim; \
    test -d thirdparties/SMPLSim/smpl_sim; \
    printf '\n[OK] initialized extra runtime submodule for gmr_to_holomotion:\n'; \
    git submodule status -- thirdparties/SMPLSim

# 目的：把运行期 run.md 里的补洞前移到镜像：pyzmq 属于 deploy 运行依赖，不要启动后 pip install zmq。
RUN set -eux; \
    /root/miniconda3/bin/conda run --no-capture-output -n holomotion_deploy \
      python -m pip install -U pyzmq

# 目的：创建 GVHMR 环境。
# 稳定策略：
#   1. torch / torchvision / torchaudio / CUDA 依赖全部从本地 pytorch_whl 安装，不联网。
#   2. 普通 PyPI 包沿用前面全局 pip 清华 TUNA 配置。
#   3. chumpy 老包单独 --no-build-isolation 安装。
#   4. pytorch3d 使用本地 wheel，完全不访问 dl.fbaipublicfiles.com。
#   5. yacs 在 build 期装好，run.md 不再补装。
RUN set -eux; \
    /root/miniconda3/bin/conda create -y -n gvhmr python=3.10 pip; \
    printf '%s\n' \
      'from pathlib import Path' \
      '' \
      'src = Path("/opt/rmo/repos/holomotion/thirdparties/GVHMR/requirements.txt")' \
      'dst = Path("/tmp/gvhmr_requirements_rmo.txt")' \
      '' \
      'out = []' \
      'for raw in src.read_text().splitlines():' \
      '    line = raw.strip()' \
      '    low = line.lower()' \
      '    if not line or line.startswith("#"):' \
      '        out.append(raw)' \
      '        continue' \
      '    if low.startswith("--extra-index-url") or low.startswith("--index-url") or low.startswith("-i "):' \
      '        out.append(f"# [rmo skipped: index line disabled] {raw}")' \
      '        continue' \
      '    if low.startswith("torch==") or low.startswith("torchvision==") or low.startswith("torchaudio=="):' \
      '        out.append(f"# [rmo skipped: installed from local PyTorch wheelhouse] {raw}")' \
      '        continue' \
      '    if low.startswith("pytorch3d") or "pytorch3d @" in low or "dl.fbaipublicfiles.com" in low:' \
      '        out.append(f"# [rmo skipped: installed from local PyTorch3D wheel] {raw}")' \
      '        continue' \
      '    if low.startswith("chumpy"):' \
      '        out.append(f"# [rmo skipped: installed separately with --no-build-isolation] {raw}")' \
      '        continue' \
      '    out.append(raw)' \
      '' \
      'dst.write_text(chr(10).join(out) + chr(10))' \
      > /tmp/rmo_make_gvhmr_requirements.py; \
    printf '%s\n' \
      '#!/usr/bin/env bash' \
      'set -euxo pipefail' \
      '' \
      'echo "[1/7] check local wheels"' \
      'test -f /opt/rmo/wheelhouse/pytorch/torch-2.3.0+cu121-cp310-cp310-linux_x86_64.whl' \
      'test -f /opt/rmo/wheelhouse/pytorch/torchvision-0.18.0+cu121-cp310-cp310-linux_x86_64.whl' \
      'test -f /opt/rmo/wheelhouse/pytorch/torchaudio-2.3.0+cu121-cp310-cp310-linux_x86_64.whl' \
      'test -f /opt/rmo/wheelhouse/pytorch3d/pytorch3d-0.7.6-cp310-cp310-linux_x86_64.whl' \
      '' \
      'echo "[2/7] install basic build tools"' \
      'python -m pip install -U pip setuptools wheel' \
      '' \
      'echo "[3/7] install local PyTorch wheels only"' \
      'python -m pip install --no-index --find-links /opt/rmo/wheelhouse/pytorch "torch==2.3.0+cu121" "torchvision==0.18.0+cu121" "torchaudio==2.3.0+cu121"' \
      '' \
      'echo "[4/7] install chumpy separately"' \
      'python -m pip install "numpy==1.23.5" "cython<3" six' \
      'python -m pip install --no-build-isolation "chumpy==0.70"' \
      '' \
      'echo "[5/7] install GVHMR requirements with local-wheel packages removed"' \
      'python /tmp/rmo_make_gvhmr_requirements.py' \
      'cd /opt/rmo/repos/holomotion/thirdparties/GVHMR' \
      'python -m pip install -r /tmp/gvhmr_requirements_rmo.txt' \
      '' \
      'echo "[6/7] install local PyTorch3D wheel, GVHMR editable package, and HoloMotion-side utility dependency"' \
      'python -m pip install --no-index --no-deps /opt/rmo/wheelhouse/pytorch3d/pytorch3d-0.7.6-cp310-cp310-linux_x86_64.whl' \
      'python -m pip install -e /opt/rmo/repos/holomotion/thirdparties/GVHMR --no-build-isolation' \
      'python -m pip install yacs' \
      '' \
      'echo "[7/7] import check"' \
      'export PYTHONPATH="/opt/rmo/repos/holomotion/thirdparties/GVHMR${PYTHONPATH:+:${PYTHONPATH}}"' \
      'python -c "import sys, numpy, torch, torchvision, torchaudio, chumpy, pytorch3d, yacs; import hmr4d; print(\"python\", sys.executable); print(\"numpy\", numpy.__version__); print(\"torch\", torch.__version__, \"cuda\", torch.version.cuda, \"cuda_available\", torch.cuda.is_available()); print(\"torchvision\", torchvision.__version__); print(\"torchaudio\", torchaudio.__version__); print(\"chumpy ok\", getattr(chumpy, \"__version__\", \"unknown\")); print(\"pytorch3d\", pytorch3d.__version__); print(\"hmr4d from\", getattr(hmr4d, \"__file__\", \"unknown\"))"' \
      > /tmp/rmo_install_gvhmr.sh; \
    chmod +x /tmp/rmo_install_gvhmr.sh; \
    /root/miniconda3/bin/conda run --no-capture-output -n gvhmr bash /tmp/rmo_install_gvhmr.sh; \
    rm -f /tmp/rmo_install_gvhmr.sh /tmp/rmo_make_gvhmr_requirements.py

# 目的：创建独立 gmr 环境，只覆盖 GMR + gmr_to_holomotion，不再构建 holomotion_train / IsaacLab。
# 依赖边界：
#   GMR scripts/smpl_to_smplx.py: numpy, tqdm。
#   GMR scripts/smplx_to_robot_dataset.py: mujoco, numpy, scipy, tqdm, natsort, rich, torch, psutil, smplx, GMR package。
#   GMR package setup.py: loop_rate_limiters, mink, mujoco, numpy, scipy, qpsolvers[proxqp], rich, tqdm, opencv-python, natsort, psutil, protobuf, redis[hiredis], imageio[ffmpeg]。
#   GMR default solver is daqp, so install daqp explicitly in addition to qpsolvers[proxqp]。
#   HoloMotion gmr_to_holomotion.py: joblib, numpy, torch, hydra-core, omegaconf, tqdm, loguru, ray, scipy。
#   HoloMotion HumanoidBatch imported by gmr_to_holomotion: open3d, lxml, easydict, smpl_sim。
RUN set -eux; \
    /root/miniconda3/bin/conda create -y -n gmr python=3.10 pip; \
    printf '%s\n' \
      '#!/usr/bin/env bash' \
      'set -euxo pipefail' \
      '' \
      'echo "[1/8] check local PyTorch wheels"' \
      'test -f /opt/rmo/wheelhouse/pytorch/torch-2.3.0+cu121-cp310-cp310-linux_x86_64.whl' \
      'test -f /opt/rmo/wheelhouse/pytorch/torchvision-0.18.0+cu121-cp310-cp310-linux_x86_64.whl' \
      'test -f /opt/rmo/wheelhouse/pytorch/torchaudio-2.3.0+cu121-cp310-cp310-linux_x86_64.whl' \
      '' \
      'echo "[2/8] install basic build tools"' \
      'python -m pip install -U pip setuptools wheel' \
      '' \
      'echo "[3/8] install local PyTorch wheels only"' \
      'python -m pip install --no-index --find-links /opt/rmo/wheelhouse/pytorch "torch==2.3.0+cu121" "torchvision==0.18.0+cu121" "torchaudio==2.3.0+cu121"' \
      '' \
      'echo "[4/8] install non-GitHub runtime dependencies for GMR and gmr_to_holomotion"' \
      'python -m pip install "numpy==1.26.4" scipy joblib hydra-core omegaconf tqdm loguru ray yacs pyyaml' \
      'python -m pip install loop_rate_limiters mink mujoco "qpsolvers[proxqp]" daqp rich opencv-python natsort psutil protobuf "redis[hiredis]" "imageio[ffmpeg]"' \
      'python -m pip install open3d lxml easydict numpy-stl termcolor torchgeometry scikit-image autograd scikit-learn gym gymnasium dm_env pyvirtualdisplay geoopt chardet' \
      '' \
      'echo "[5/8] install local smplx instead of GitHub smplx dependency"' \
      'python -m pip install -e /opt/rmo/repos/holomotion/thirdparties/smplx --no-deps' \
      '' \
      'echo "[6/8] install local SMPLSim for smpl_sim.poselib used by HoloMotion HumanoidBatch"' \
      'python -m pip install -e /opt/rmo/repos/holomotion/thirdparties/SMPLSim --no-deps' \
      '' \
      'echo "[7/8] install local GMR without letting setup.py fetch smplx from GitHub"' \
      'python -m pip install -e /opt/rmo/repos/holomotion/thirdparties/GMR --no-deps' \
      '' \
      'echo "[8/8] import check for exact pipeline modules"' \
      'export HoloMotion_ROOT="/opt/rmo/repos/holomotion"' \
      'export GMR_ROOT="/opt/rmo/repos/holomotion/thirdparties/GMR"' \
      'export PYTHONPATH="${HoloMotion_ROOT}:${GMR_ROOT}${PYTHONPATH:+:${PYTHONPATH}}"' \
      'python -c "import sys; import numpy, torch, scipy, joblib, hydra, omegaconf, loguru, ray, yaml, yacs; import mujoco, mink, qpsolvers, daqp, open3d, lxml, easydict; import smplx, smpl_sim; import general_motion_retargeting; from holomotion.src.motion_retargeting.utils.torch_humanoid_batch import HumanoidBatch; from holomotion.src.motion_retargeting.holomotion_preprocess import HoloMotionPreprocessor; print(\"python\", sys.executable); print(\"torch\", torch.__version__, \"cuda\", torch.version.cuda, \"cuda_available\", torch.cuda.is_available()); print(\"numpy\", numpy.__version__); print(\"gmr\", general_motion_retargeting.__file__); print(\"smpl_sim\", smpl_sim.__file__); print(\"HumanoidBatch import ok\", HumanoidBatch); print(\"HoloMotionPreprocessor import ok\", HoloMotionPreprocessor)"' \
      > /tmp/rmo_install_gmr.sh; \
    chmod +x /tmp/rmo_install_gmr.sh; \
    /root/miniconda3/bin/conda run --no-capture-output -n gmr bash /tmp/rmo_install_gmr.sh; \
    rm -f /tmp/rmo_install_gmr.sh

# 目的：把 GMR 的内存暂停阈值从硬编码 30GB 改成运行期可控，默认 2GB，避免机器可用内存小于 30GB 时永久 pause。
RUN set -eux; \
    python3 -c "from pathlib import Path; p=Path('/opt/rmo/repos/holomotion/thirdparties/GMR/scripts/smplx_to_robot_dataset.py'); s=p.read_text(); old='def check_memory(threshold_gb=30):'; new='def check_memory(threshold_gb=float(os.environ.get(\\\"RMO_GMR_MIN_AVAILABLE_GB\\\", \\\"2\\\"))):'; assert old in s, 'GMR memory guard signature not found'; p.write_text(s.replace(old, new, 1)); print('patched', p)"; \
    grep -n 'def check_memory' /opt/rmo/repos/holomotion/thirdparties/GMR/scripts/smplx_to_robot_dataset.py

# 目的：针对 unitree_mujoco 仿真把 HoloMotion 网络接口固定到 lo，并编译 HoloMotion ROS2 workspace。
# 注意：ROS2 setup.bash 不是 nounset-safe，所以这里用 set -ex，不用 set -eux。
# 注意：此处仍然使用系统 Python，不激活 conda。
# 注意：src/models / src/motion_data 可以为空；运行期用 rmo-link-workspace-assets 链接真实资产。
RUN set -ex; \
    cd /opt/rmo/repos/holomotion/deployment/unitree_g1_ros2_29dof; \
    sed -i 's/network_interface = "eth0"/network_interface = "lo"/' \
      src/launch/holomotion_29dof_launch.py; \
    find src/motion_data -maxdepth 1 -type f -name '*.npz' -print | sort || true; \
    source /opt/ros/humble/setup.bash; \
    source /root/unitree_ros2/setup_local.sh; \
    export ROS_DOMAIN_ID=1; \
    which python3; \
    python3 -c 'import sys; print(sys.executable); import em; print("empy ok")'; \
    colcon build --symlink-install

# 目的：默认交互 shell 自动进入 ROS2 / Unitree 环境。
# 注意：.bashrc 只加载 ROS2 / Unitree，不自动激活任何 conda env，避免污染系统 Python / colcon。
# 独立环境：
#   source /opt/rmo/env_gvhmr.bash
#   source /opt/rmo/env_gmr.bash
#   source /opt/rmo/env_holomotion_deploy.bash
RUN set -eux; \
    printf '%s\n' \
      '# ROS2 + Unitree runtime environment.' \
      '# Safe to source from interactive shells and scripts.' \
      '' \
      'if [ "${RMO_ROS_ENV_LOADED:-0}" = "1" ]; then' \
      '  return 0 2>/dev/null || exit 0' \
      'fi' \
      'export RMO_ROS_ENV_LOADED=1' \
      '' \
      'source /opt/ros/humble/setup.bash' \
      'source /root/unitree_ros2/setup_local.sh' \
      '' \
      'export ROS_DOMAIN_ID=1' \
      'export RMW_IMPLEMENTATION=rmw_cyclonedds_cpp' \
      '' \
      'export HF_ENDPOINT=https://hf-mirror.com' \
      'export HF_HUB_DISABLE_XET=1' \
      'export PIP_INDEX_URL=https://pypi.tuna.tsinghua.edu.cn/simple' \
      'export PIP_TRUSTED_HOST=pypi.tuna.tsinghua.edu.cn' \
      '' \
      'export CYCLONEDDS_HOME=/root/cyclonedds/install' \
      'export ROBOT_REPOS=/opt/rmo/repos' \
      'export WORKSPACE=/workspace' \
      '' \
      'export CMAKE_PREFIX_PATH="/root/cyclonedds/install:/opt/unitree_robotics${CMAKE_PREFIX_PATH:+:${CMAKE_PREFIX_PATH}}"' \
      'export LD_LIBRARY_PATH="/root/cyclonedds/install/lib:/opt/unitree_robotics/lib:/usr/local/cuda/lib64${LD_LIBRARY_PATH:+:${LD_LIBRARY_PATH}}"' \
      > /opt/rmo/ros_env.bash; \
    printf '%s\n' \
      '# GVHMR environment: video -> SMPL.' \
      '# Usage: source /opt/rmo/env_gvhmr.bash' \
      '' \
      'source /opt/rmo/ros_env.bash' \
      'source /root/miniconda3/etc/profile.d/conda.sh' \
      'conda activate gvhmr' \
      '' \
      'export GVHMR_CONDA_PREFIX="/root/miniconda3/envs/gvhmr"' \
      'export CUDA_HOME="${CONDA_PREFIX}"' \
      'export PYTHONNOUSERSITE=1' \
      'export HYDRA_FULL_ERROR=1' \
      '' \
      'export HoloMotion_ROOT="/opt/rmo/repos/holomotion"' \
      'export GVHMR_ROOT="/opt/rmo/repos/holomotion/thirdparties/GVHMR"' \
      'export PYTHONPATH="${GVHMR_ROOT}:${HoloMotion_ROOT}${PYTHONPATH:+:${PYTHONPATH}}"' \
      'export LD_LIBRARY_PATH="${CONDA_PREFIX}/lib:${CONDA_PREFIX}/lib/stubs${LD_LIBRARY_PATH:+:${LD_LIBRARY_PATH}}"' \
      > /opt/rmo/env_gvhmr.bash; \
    printf '%s\n' \
      '# GMR + HoloMotion motion conversion environment.' \
      '# Usage: source /opt/rmo/env_gmr.bash' \
      '' \
      'source /opt/rmo/ros_env.bash' \
      'source /root/miniconda3/etc/profile.d/conda.sh' \
      'conda activate gmr' \
      '' \
      'export GMR_CONDA_PREFIX="/root/miniconda3/envs/gmr"' \
      'export CUDA_HOME="${CONDA_PREFIX}"' \
      'export PYTHONNOUSERSITE=1' \
      'export HYDRA_FULL_ERROR=1' \
      '' \
      'export HoloMotion_ROOT="/opt/rmo/repos/holomotion"' \
      'export GMR_ROOT="/opt/rmo/repos/holomotion/thirdparties/GMR"' \
      'export PYTHONPATH="${HoloMotion_ROOT}:${GMR_ROOT}${PYTHONPATH:+:${PYTHONPATH}}"' \
      'export LD_LIBRARY_PATH="${CONDA_PREFIX}/lib:${CONDA_PREFIX}/lib/stubs${LD_LIBRARY_PATH:+:${LD_LIBRARY_PATH}}"' \
      > /opt/rmo/env_gmr.bash; \
    printf '%s\n' \
      '# HoloMotion deploy environment: ROS2 launch + ONNX + Unitree SDK2 Python.' \
      '# Usage: source /opt/rmo/env_holomotion_deploy.bash' \
      '' \
      'source /opt/rmo/ros_env.bash' \
      'source /root/miniconda3/etc/profile.d/conda.sh' \
      'conda activate holomotion_deploy' \
      '' \
      'export Deploy_CONDA_PREFIX="/root/miniconda3/envs/holomotion_deploy"' \
      'export CUDA_HOME="${CONDA_PREFIX}"' \
      'export PYTHONNOUSERSITE=1' \
      'export HYDRA_FULL_ERROR=1' \
      '' \
      'export HoloMotion_ROOT="/opt/rmo/repos/holomotion"' \
      'export PYTHONPATH="${HoloMotion_ROOT}${PYTHONPATH:+:${PYTHONPATH}}"' \
      'export LIBRARY_PATH="${CONDA_PREFIX}/lib:${CONDA_PREFIX}/lib/stubs${LIBRARY_PATH:+:${LIBRARY_PATH}}"' \
      'export LD_LIBRARY_PATH="${CONDA_PREFIX}/lib:${CONDA_PREFIX}/lib/stubs${LD_LIBRARY_PATH:+:${LD_LIBRARY_PATH}}"' \
      > /opt/rmo/env_holomotion_deploy.bash; \
    printf '%s\n' \
      '' \
      '# RMO default interactive shell environment.' \
      'if [ -f /opt/rmo/ros_env.bash ]; then' \
      '  source /opt/rmo/ros_env.bash' \
      'fi' \
      '' \
      'alias rmo-env-gvhmr="source /opt/rmo/env_gvhmr.bash"' \
      'alias rmo-env-gmr="source /opt/rmo/env_gmr.bash"' \
      'alias rmo-env-deploy="source /opt/rmo/env_holomotion_deploy.bash"' \
      >> /root/.bashrc

# 目的：提供一个构建期已安装的 MuJoCo 配置工具，run.md 不再用临时 Python 给 Dockerfile 擦屁股。
RUN set -eux; \
    printf '%s\n' \
      '#!/usr/bin/env python3' \
      'import re' \
      'import sys' \
      'from pathlib import Path' \
      '' \
      'cfg = Path(sys.argv[1])' \
      'jsdev = sys.argv[2]' \
      'text = cfg.read_text()' \
      '' \
      'pairs = {' \
      '    "use_joystick": "1",' \
      '    "joystick_type": "\"xbox\"",' \
      '    "joystick_device": f"\"{jsdev}\"",' \
      '    "joystick_bits": "16",' \
      '    "enable_elastic_band": "1",' \
      '    "domain_id": "1",' \
      '    "interface": "\"lo\"",' \
      '}' \
      '' \
      'def set_yaml_scalar(src: str, key: str, value: str) -> str:' \
      '    pattern = rf"^(\s*{re.escape(key)}\s*:\s*).*$"' \
      '    if re.search(pattern, src, flags=re.M):' \
      '        return re.sub(pattern, lambda m: m.group(1) + value, src, flags=re.M)' \
      '    return src.rstrip() + "\n" + key + ": " + value + "\n"' \
      '' \
      'for key, value in pairs.items():' \
      '    text = set_yaml_scalar(text, key, value)' \
      '' \
      'cfg.write_text(text)' \
      'print(text, end="")' \
      > /usr/local/lib/rmo_configure_unitree_mujoco.py; \
    chmod +x /usr/local/lib/rmo_configure_unitree_mujoco.py; \
    printf '%s\n' \
      '#!/usr/bin/env bash' \
      'set -euo pipefail' \
      'CFG="${1:-/opt/rmo/repos/unitree_mujoco/simulate/config.yaml}"' \
      'JSDEV="${JSDEV:-/dev/input/js0}"' \
      'exec python3 /usr/local/lib/rmo_configure_unitree_mujoco.py "$CFG" "$JSDEV"' \
      > /usr/local/bin/rmo-configure-unitree-mujoco; \
    chmod +x /usr/local/bin/rmo-configure-unitree-mujoco; \
    printf '%s\n' \
      '#!/usr/bin/env bash' \
      'set -euo pipefail' \
      'cd /opt/rmo/repos/unitree_mujoco/simulate/build' \
      'rmo-configure-unitree-mujoco ../config.yaml' \
      'exec ./unitree_mujoco -i 1 -n lo -r g1 -s scene_29dof.xml' \
      > /usr/local/bin/rmo-launch-unitree-mujoco-g1; \
    chmod +x /usr/local/bin/rmo-launch-unitree-mujoco-g1

# 目的：运行期整理 /workspace 资产。
# 输入约定：
#   /workspace/HoloMotion_v1.2/
#   /workspace/SMPL_python_v.1.1.0.zip
#   /workspace/models_smplx_v1_1.zip
#   /workspace/checkpoints/
#   /workspace/motion_clips/
# 行为：
#   1. HoloMotion 模型目录 ln 到 deployment src/models。
#   2. SMPL / SMPL-X zip 解压到 HoloMotion thirdparties/smpl_models。
#   3. GVHMR / GMR 需要的 body_models 目录用 symlink 指向同一份 SMPL / SMPL-X。
#   4. GVHMR checkpoints 从 /workspace/checkpoints 按文件名模式 symlink。
#   5. 缺文件只 WARNING，不让脚本失败；wrapper 会对必需文件做 hard preflight。
RUN set -eux; \
    printf '%s\n' \
      '#!/usr/bin/env bash' \
      'set -u' \
      '' \
      'WORKSPACE_DIR="${1:-/workspace}"' \
      'H="/opt/rmo/repos/holomotion"' \
      'DEPLOY="$H/deployment/unitree_g1_ros2_29dof"' \
      'GV="$H/thirdparties/GVHMR"' \
      'GMR="$H/thirdparties/GMR"' \
      'ASSET_ROOT="$H/thirdparties/smpl_models"' \
      'EXTRACT_ROOT="/opt/rmo/runtime_assets"' \
      '' \
      'log() { printf "[INFO] %s\n" "$*"; }' \
      'ok() { printf "[ OK ] %s\n" "$*"; }' \
      'warn() { printf "[WARN] %s\n" "$*" >&2; }' \
      '' \
      'find_one_any() {' \
      '  local root="$1"' \
      '  shift' \
      '  local pat=""' \
      '  local hit=""' \
      '  for pat in "$@"; do' \
      '    hit="$(find "$root" -type f -name "$pat" -print -quit 2>/dev/null || true)"' \
      '    if [ -n "$hit" ]; then' \
      '      printf "%s\n" "$hit"' \
      '      return 0' \
      '    fi' \
      '  done' \
      '  return 0' \
      '}' \
      '' \
      'link_file() {' \
      '  local src="$1"' \
      '  local dst="$2"' \
      '  local label="$3"' \
      '  mkdir -p "$(dirname "$dst")"' \
      '  if [ -e "$src" ]; then' \
      '    rm -f "$dst"' \
      '    ln -s "$src" "$dst"' \
      '    ok "$label: $dst -> $src"' \
      '  else' \
      '    warn "$label missing source: $src"' \
      '  fi' \
      '}' \
      '' \
      'link_dir() {' \
      '  local src="$1"' \
      '  local dst="$2"' \
      '  local label="$3"' \
      '  mkdir -p "$(dirname "$dst")"' \
      '  if [ -d "$src" ]; then' \
      '    rm -rf "$dst"' \
      '    ln -s "$src" "$dst"' \
      '    ok "$label: $dst -> $src"' \
      '  else' \
      '    warn "$label missing source directory: $src"' \
      '  fi' \
      '}' \
      '' \
      'log "Workspace: $WORKSPACE_DIR"' \
      'log "HoloMotion root: $H"' \
      'mkdir -p "$DEPLOY/src/models" "$DEPLOY/src/motion_data" "$ASSET_ROOT/smpl" "$ASSET_ROOT/smplx" "$EXTRACT_ROOT"' \
      '' \
      'log "Step 1/5: link HoloMotion v1.2 deploy models"' \
      'MODEL_ROOT="$WORKSPACE_DIR/HoloMotion_v1.2"' \
      'VEL_SRC="$MODEL_ROOT/holomotion_v1.2_velocity_tracking_model"' \
      'MOT_SRC="$MODEL_ROOT/holomotion_v1.2_motion_tracking_model"' \
      'link_dir "$VEL_SRC" "$DEPLOY/src/models/velocity_tracking_model" "velocity tracking model"' \
      'link_dir "$MOT_SRC" "$DEPLOY/src/models/motion_tracking_model" "motion tracking model"' \
      '[ -f "$VEL_SRC/exported/model_29500.onnx" ] || warn "velocity ONNX not found: $VEL_SRC/exported/model_29500.onnx"' \
      '[ -f "$MOT_SRC/exported/model.onnx" ] || warn "motion ONNX not found: $MOT_SRC/exported/model.onnx"' \
      '' \
      'log "Step 2/5: prepare runtime motion clip directory"' \
      'mkdir -p "$WORKSPACE_DIR/motion_clips"' \
      'rm -rf "$DEPLOY/src/motion_data"' \
      'ln -s "$WORKSPACE_DIR/motion_clips" "$DEPLOY/src/motion_data"' \
      'ok "motion_data: $DEPLOY/src/motion_data -> $WORKSPACE_DIR/motion_clips"' \
      '' \
      'log "Step 3/5: extract and link SMPL models"' \
      'SMPL_ZIP="$WORKSPACE_DIR/SMPL_python_v.1.1.0.zip"' \
      'SMPL_EXTRACT="$EXTRACT_ROOT/smpl_python"' \
      'if [ -f "$SMPL_ZIP" ]; then' \
      '  mkdir -p "$SMPL_EXTRACT"' \
      '  unzip -q -o "$SMPL_ZIP" -d "$SMPL_EXTRACT"' \
      '  SMPL_MODELS_DIR="$(find "$SMPL_EXTRACT" -type d -path "*/smpl/models" -print -quit 2>/dev/null || true)"' \
      '  if [ -n "$SMPL_MODELS_DIR" ]; then' \
      '    link_file "$SMPL_MODELS_DIR/basicmodel_f_lbs_10_207_0_v1.1.0.pkl" "$ASSET_ROOT/smpl/SMPL_FEMALE.pkl" "SMPL_FEMALE.pkl"' \
      '    link_file "$SMPL_MODELS_DIR/basicmodel_m_lbs_10_207_0_v1.1.0.pkl" "$ASSET_ROOT/smpl/SMPL_MALE.pkl" "SMPL_MALE.pkl"' \
      '    link_file "$SMPL_MODELS_DIR/basicmodel_neutral_lbs_10_207_0_v1.1.0.pkl" "$ASSET_ROOT/smpl/SMPL_NEUTRAL.pkl" "SMPL_NEUTRAL.pkl"' \
      '  else' \
      '    warn "cannot find smpl/models inside $SMPL_ZIP"' \
      '  fi' \
      'else' \
      '  warn "SMPL zip not found: $SMPL_ZIP"' \
      'fi' \
      '' \
      'log "Step 4/5: extract and link SMPL-X models"' \
      'SMPLX_ZIP="$WORKSPACE_DIR/models_smplx_v1_1.zip"' \
      'SMPLX_EXTRACT="$EXTRACT_ROOT/smplx"' \
      'if [ -f "$SMPLX_ZIP" ]; then' \
      '  mkdir -p "$SMPLX_EXTRACT"' \
      '  unzip -q -o "$SMPLX_ZIP" -d "$SMPLX_EXTRACT"' \
      '  SMPLX_MODELS_DIR="$(find "$SMPLX_EXTRACT" -type d -path "*/models/smplx" -print -quit 2>/dev/null || true)"' \
      '  if [ -z "$SMPLX_MODELS_DIR" ]; then' \
      '    SMPLX_MODELS_DIR="$(find "$SMPLX_EXTRACT" -type d -path "*/smplx" -print -quit 2>/dev/null || true)"' \
      '  fi' \
      '  if [ -n "$SMPLX_MODELS_DIR" ]; then' \
      '    for f in SMPLX_FEMALE.npz SMPLX_MALE.npz SMPLX_NEUTRAL.npz SMPLX_FEMALE.pkl SMPLX_MALE.pkl SMPLX_NEUTRAL.pkl; do' \
      '      link_file "$SMPLX_MODELS_DIR/$f" "$ASSET_ROOT/smplx/$f" "$f"' \
      '    done' \
      '  else' \
      '    warn "cannot find models/smplx inside $SMPLX_ZIP"' \
      '  fi' \
      'else' \
      '  warn "SMPL-X zip not found: $SMPLX_ZIP"' \
      'fi' \
      '' \
      'log "Step 5/5: link body models and GVHMR checkpoints"' \
      'mkdir -p "$GV/inputs/checkpoints/body_models/smpl" "$GV/inputs/checkpoints/body_models/smplx"' \
      'mkdir -p "$GMR/assets/body_models/smpl" "$GMR/assets/body_models/smplx"' \
      'for f in "$ASSET_ROOT"/smpl/SMPL_*.pkl; do' \
      '  [ -e "$f" ] || continue' \
      '  base="$(basename "$f")"' \
      '  link_file "$f" "$GV/inputs/checkpoints/body_models/smpl/$base" "GVHMR SMPL $base"' \
      '  link_file "$f" "$GMR/assets/body_models/smpl/$base" "GMR SMPL $base"' \
      'done' \
      'for f in "$ASSET_ROOT"/smplx/SMPLX_*; do' \
      '  [ -e "$f" ] || continue' \
      '  base="$(basename "$f")"' \
      '  link_file "$f" "$GV/inputs/checkpoints/body_models/smplx/$base" "GVHMR SMPL-X $base"' \
      '  link_file "$f" "$GMR/assets/body_models/smplx/$base" "GMR SMPL-X $base"' \
      'done' \
      'CKPT_ROOT="$WORKSPACE_DIR/checkpoints"' \
      'if [ -d "$CKPT_ROOT" ]; then' \
      '  mkdir -p "$GV/inputs/checkpoints/gvhmr" "$GV/inputs/checkpoints/hmr2" "$GV/inputs/checkpoints/vitpose" "$GV/inputs/checkpoints/yolo" "$GV/inputs/checkpoints/dpvo"' \
      '  GVHMR_CKPT="$(find_one_any "$CKPT_ROOT" "gvhmr_siga24_release.ckpt" "*gvhmr*.ckpt")"' \
      '  HMR2_CKPT="$(find_one_any "$CKPT_ROOT" "epoch=10-step=25000.ckpt" "*hmr2*.ckpt")"' \
      '  VITPOSE_CKPT="$(find_one_any "$CKPT_ROOT" "vitpose-h-multi-coco.pth" "*vitpose*.pth")"' \
      '  YOLO_CKPT="$(find_one_any "$CKPT_ROOT" "yolov8x.pt" "yolov8*.pt" "*yolo*.pt")"' \
      '  DPVO_CKPT="$(find_one_any "$CKPT_ROOT" "dpvo.pth" "*dpvo*.pth")"' \
      '  [ -n "$GVHMR_CKPT" ] && link_file "$GVHMR_CKPT" "$GV/inputs/checkpoints/gvhmr/gvhmr_siga24_release.ckpt" "GVHMR checkpoint" || warn "GVHMR checkpoint not found under $CKPT_ROOT"' \
      '  [ -n "$HMR2_CKPT" ] && link_file "$HMR2_CKPT" "$GV/inputs/checkpoints/hmr2/epoch=10-step=25000.ckpt" "HMR2 checkpoint" || warn "HMR2 checkpoint not found under $CKPT_ROOT"' \
      '  [ -n "$VITPOSE_CKPT" ] && link_file "$VITPOSE_CKPT" "$GV/inputs/checkpoints/vitpose/vitpose-h-multi-coco.pth" "ViTPose checkpoint" || warn "ViTPose checkpoint not found under $CKPT_ROOT"' \
      '  [ -n "$YOLO_CKPT" ] && link_file "$YOLO_CKPT" "$GV/inputs/checkpoints/yolo/yolov8x.pt" "YOLO checkpoint" || warn "YOLO checkpoint not found under $CKPT_ROOT"' \
      '  [ -n "$DPVO_CKPT" ] && link_file "$DPVO_CKPT" "$GV/inputs/checkpoints/dpvo/dpvo.pth" "DPVO checkpoint" || warn "DPVO checkpoint not found under $CKPT_ROOT; OK when STATIC_CAMERA=1."' \
      'else' \
      '  warn "checkpoints directory not found: $CKPT_ROOT"' \
      'fi' \
      'log "Summary"' \
      'printf "  HoloMotion models:\n"' \
      'find "$DEPLOY/src/models" -maxdepth 3 \( -type f -o -type l \) -print 2>/dev/null | sort || true' \
      'printf "  Motion clip directory:\n"' \
      'ls -ld "$DEPLOY/src/motion_data" "$WORKSPACE_DIR/motion_clips" || true' \
      'printf "  GVHMR checkpoints/body models:\n"' \
      'find "$GV/inputs/checkpoints" -maxdepth 3 \( -type f -o -type l \) -print 2>/dev/null | sort || true' \
      'exit 0' \
      > /usr/local/bin/rmo-link-workspace-assets; \
    chmod +x /usr/local/bin/rmo-link-workspace-assets

# 目的：提供 videos -> GVHMR -> SMPL -> SMPL-X -> GMR -> HoloMotion npz 的一键 wrapper。
# 默认输入：/workspace/videos
# 默认输出：/workspace/motion_pipeline/<run_name>/ 和 /workspace/motion_clips/*.npz
RUN set -eux; \
    printf '%s\n' \
      '#!/usr/bin/env bash' \
      'set -euo pipefail' \
      '' \
      'H="/opt/rmo/repos/holomotion"' \
      'INPUT_DIR="${1:-/workspace/videos}"' \
      'RUN_NAME="${2:-video_batch}"' \
      'WORKSPACE_DIR="${WORKSPACE_DIR:-/workspace}"' \
      'STATIC_CAMERA="${STATIC_CAMERA:-1}"' \
      'GENDER="${GENDER:-neutral}"' \
      'NUM_CPUS="${NUM_CPUS:-4}"' \
      'TARGET_FPS="${TARGET_FPS:-50}"' \
      'ROBOT_NAME="${ROBOT_NAME:-unitree_g1}"' \
      'PREPROCESS_PIPELINE="${PREPROCESS_PIPELINE:-[filename_as_motionkey,legacy_to_ref_keys,slicing,add_padding,tagging]}"' \
      '' \
      'WORK="$WORKSPACE_DIR/motion_pipeline/$RUN_NAME"' \
      'VIDEOS_30="$WORK/00_videos_30fps"' \
      'GVHMR_OUT="$WORK/01_gvhmr_raw"' \
      'SMPL_COLLECTED="$WORK/02_collected_smpl"' \
      'SMPLX_DIR="$WORK/03_smplx"' \
      'GMR_DIR="$WORK/04_gmr_robot"' \
      'HOLO_DIR="$WORK/05_holomotion_npz"' \
      'DEBUG_DIR="$WORK/debug"' \
      'CLIP_DIR="$WORKSPACE_DIR/motion_clips"' \
      '' \
      'log() { printf "[INFO] %s\n" "$*"; }' \
      'ok() { printf "[ OK ] %s\n" "$*"; }' \
      'warn() { printf "[WARN] %s\n" "$*" >&2; }' \
      'die() { printf "[FAIL] %s\n" "$*" >&2; exit 2; }' \
      'require_path() { [ -e "$1" ] || die "$2 missing: $1"; }' \
      'require_dir() { [ -d "$1" ] || die "$2 missing directory: $1"; }' \
      '' \
      'GV="$H/thirdparties/GVHMR"' \
      'GMR="$H/thirdparties/GMR"' \
      'DEPLOY="$H/deployment/unitree_g1_ros2_29dof"' \
      '' \
      'log "Hard preflight for video-to-motion pipeline."' \
      'require_dir "$INPUT_DIR" "input video directory"' \
      'require_path "$GV/inputs/checkpoints/body_models/smpl/SMPL_NEUTRAL.pkl" "GVHMR SMPL neutral model"' \
      'require_path "$GV/inputs/checkpoints/body_models/smplx/SMPLX_NEUTRAL.npz" "GVHMR SMPL-X neutral npz model"' \
      'require_path "$GMR/assets/body_models/smplx/SMPLX_NEUTRAL.npz" "GMR SMPL-X neutral npz model"' \
      'require_path "$GV/inputs/checkpoints/gvhmr/gvhmr_siga24_release.ckpt" "GVHMR checkpoint"' \
      'require_path "$GV/inputs/checkpoints/hmr2/epoch=10-step=25000.ckpt" "HMR2 checkpoint"' \
      'require_path "$GV/inputs/checkpoints/vitpose/vitpose-h-multi-coco.pth" "ViTPose checkpoint"' \
      'require_path "$GV/inputs/checkpoints/yolo/yolov8x.pt" "YOLO checkpoint"' \
      'require_path "$H/holomotion/src/data_curation/video_to_smpl_gvhmr.py" "HoloMotion GVHMR curation script"' \
      'require_path "$GMR/scripts/smpl_to_smplx.py" "GMR SMPL to SMPL-X converter"' \
      'require_path "$GMR/scripts/smplx_to_robot_dataset.py" "GMR SMPL-X to robot dataset converter"' \
      'require_path "$H/holomotion/src/motion_retargeting/gmr_to_holomotion.py" "HoloMotion GMR to HoloMotion converter"' \
      'require_path "$H/holomotion/src/motion_retargeting/utils/_schema.json" "HoloMotion motion schema"' \
      '' \
      'mkdir -p "$VIDEOS_30" "$GVHMR_OUT" "$SMPL_COLLECTED" "$SMPLX_DIR" "$GMR_DIR" "$HOLO_DIR" "$DEBUG_DIR" "$CLIP_DIR"' \
      'shopt -s nullglob' \
      'videos=( "$INPUT_DIR"/*.mp4 "$INPUT_DIR"/*.mov "$INPUT_DIR"/*.mkv "$INPUT_DIR"/*.MP4 "$INPUT_DIR"/*.MOV "$INPUT_DIR"/*.MKV )' \
      'if [ "${#videos[@]}" -eq 0 ]; then' \
      '  die "no video files found under $INPUT_DIR; supported: mp4/mov/mkv"' \
      'fi' \
      '' \
      'log "Step 1/7: normalize videos to 30 FPS -> $VIDEOS_30"' \
      'for v in "${videos[@]}"; do' \
      '  base="$(basename "${v%.*}")"' \
      '  out="$VIDEOS_30/${base}.mp4"' \
      '  log "ffmpeg: $v -> $out"' \
      '  ffmpeg -y -i "$v" -vf fps=30,format=yuv420p -an "$out" </dev/null' \
      'done' \
      '' \
      'log "Step 2/7: GVHMR video -> SMPL"' \
      'source /opt/rmo/env_gvhmr.bash' \
      'cd "$GV"' \
      'gvhmr_args=()' \
      'if [ "$STATIC_CAMERA" = "1" ]; then' \
      '  gvhmr_args+=("-s")' \
      '  log "STATIC_CAMERA=1, passing -s to GVHMR wrapper."' \
      'else' \
      '  log "STATIC_CAMERA=$STATIC_CAMERA, not passing -s."' \
      'fi' \
      'python "$H/holomotion/src/data_curation/video_to_smpl_gvhmr.py" --folder "$VIDEOS_30" --output_root "$GVHMR_OUT" "${gvhmr_args[@]}"' \
      'mkdir -p "$DEBUG_DIR/gvhmr"' \
      'find "$GVHMR_OUT" -type f \( -name "*.mp4" -o -name "*.MP4" \) -exec cp -f {} "$DEBUG_DIR/gvhmr/" \; 2>/dev/null || true' \
      '' \
      'log "Step 3/7: collect smpl.npz -> $SMPL_COLLECTED"' \
      'found_smpl=0' \
      'for subdir in "$GVHMR_OUT"/*; do' \
      '  [ -d "$subdir" ] || continue' \
      '  name="$(basename "$subdir")"' \
      '  if [ -f "$subdir/smpl.npz" ]; then' \
      '    cp -f "$subdir/smpl.npz" "$SMPL_COLLECTED/${name}_smpl.npz"' \
      '    ok "collected $SMPL_COLLECTED/${name}_smpl.npz"' \
      '    found_smpl=1' \
      '  else' \
      '    warn "missing $subdir/smpl.npz"' \
      '  fi' \
      'done' \
      '[ "$found_smpl" = "1" ] || die "GVHMR produced no smpl.npz files under $GVHMR_OUT"' \
      '' \
      'log "Step 4/7: SMPL -> SMPL-X, gender=$GENDER"' \
      'source /opt/rmo/env_gmr.bash' \
      'cd "$H"' \
      'python "$GMR/scripts/smpl_to_smplx.py" --src_folder "$SMPL_COLLECTED" --tgt_folder "$SMPLX_DIR" --gender "$GENDER"' \
      '' \
      'log "Step 5/7: GMR SMPL-X -> robot dataset, robot=$ROBOT_NAME"' \
      'python "$GMR/scripts/smplx_to_robot_dataset.py" --src_folder "$SMPLX_DIR" --tgt_folder "$GMR_DIR" --robot "$ROBOT_NAME" --num_cpus "$NUM_CPUS"' \
      '' \
      'log "Step 6/7: robot dataset -> HoloMotion npz, target_fps=$TARGET_FPS"' \
      'python "$H/holomotion/src/motion_retargeting/gmr_to_holomotion.py" \' \
      '  io.robot_config="$H/holomotion/config/robot/unitree/G1/29dof/29dof_training_isaaclab.yaml" \' \
      '  io.src_dir="$GMR_DIR" \' \
      '  io.out_root="$HOLO_DIR" \' \
      '  io.ref_dir="$H/holomotion/src/motion_retargeting/utils" \' \
      '  processing.target_fps="$TARGET_FPS" \' \
      '  preprocess.pipeline="$PREPROCESS_PIPELINE" \' \
      '  ray.num_workers="$NUM_CPUS"' \
      '' \
      'log "Step 7/7: install generated HoloMotion clips -> $CLIP_DIR"' \
      'found_holo=0' \
      'while IFS= read -r p; do' \
      '  [ -f "$p" ] || continue' \
      '  cp -f "$p" "$CLIP_DIR/"' \
      '  ok "installed $(basename "$p")"' \
      '  found_holo=1' \
      'done < <(find "$HOLO_DIR" -type f -name "*.npz" | sort)' \
      '[ "$found_holo" = "1" ] || die "no HoloMotion .npz produced under $HOLO_DIR"' \
      'log "Final motion clips:"' \
      'find "$CLIP_DIR" -maxdepth 1 -type f -name "*.npz" -print | sort' \
      'log "Debug videos, if produced, are under: $DEBUG_DIR"' \
      'log "You can now restart HoloMotion so it reloads motion_data."' \
      'printf "  source /opt/rmo/env_holomotion_deploy.bash\n"' \
      'printf "  cd %s\n" "$DEPLOY"' \
      'printf "  source install/setup.bash\n"' \
      'printf "  ros2 launch humanoid_control holomotion_29dof_launch.py enable_recording:=false\n"' \
      > /usr/local/bin/rmo-video-to-holomotion-motion; \
    chmod +x /usr/local/bin/rmo-video-to-holomotion-motion

# 目的：检查最终 HoloMotion motion npz 的最小格式，避免 launch 后才发现 key/shape 错误。
RUN set -eux; \
    printf '%s\n' \
      '#!/usr/bin/env python3' \
      'import sys' \
      'from pathlib import Path' \
      'import numpy as np' \
      '' \
      'root = Path(sys.argv[1] if len(sys.argv) > 1 else "/workspace/motion_clips")' \
      'keys = [' \
      '    "ref_dof_pos",' \
      '    "ref_dof_vel",' \
      '    "ref_global_translation",' \
      '    "ref_global_rotation_quat",' \
      '    "ref_global_velocity",' \
      '    "ref_global_angular_velocity",' \
      ']' \
      '' \
      'ok_all = True' \
      'files = sorted(root.glob("*.npz"))' \
      'if not files:' \
      '    print(f"[BAD] no .npz files under {root}")' \
      '    raise SystemExit(2)' \
      '' \
      'for p in files:' \
      '    print(f"\\n== {p} ==")' \
      '    data = np.load(p, allow_pickle=True)' \
      '    ok = True' \
      '' \
      '    for k in keys:' \
      '        if k not in data:' \
      '            print(f"[BAD] missing {k}")' \
      '            ok = False' \
      '            continue' \
      '        arr = data[k]' \
      '        print(f"[ OK] {k}: shape={arr.shape}, dtype={arr.dtype}")' \
      '        if not np.isfinite(arr).all():' \
      '            print(f"[BAD] {k}: contains NaN or Inf")' \
      '            ok = False' \
      '' \
      '    if "ref_dof_pos" in data:' \
      '        got = data["ref_dof_pos"].shape[-1]' \
      '        if got != 29:' \
      '            print(f"[BAD] ref_dof_pos last dim should be 29 for G1 29DoF, got {got}")' \
      '            ok = False' \
      '' \
      '    if "ref_dof_vel" in data:' \
      '        got = data["ref_dof_vel"].shape[-1]' \
      '        if got != 29:' \
      '            print(f"[BAD] ref_dof_vel last dim should be 29 for G1 29DoF, got {got}")' \
      '            ok = False' \
      '' \
      '    if "ref_global_rotation_quat" in data:' \
      '        q = data["ref_global_rotation_quat"]' \
      '        if q.shape[-1] != 4:' \
      '            got = q.shape[-1]' \
      '            print(f"[BAD] quaternion last dim should be 4, got {got}")' \
      '            ok = False' \
      '        else:' \
      '            norm = np.linalg.norm(q, axis=-1)' \
      '            print(f"[INFO] quat norm: min={norm.min():.4f}, mean={norm.mean():.4f}, max={norm.max():.4f}")' \
      '' \
      '    if not ok:' \
      '        ok_all = False' \
      '' \
      'raise SystemExit(0 if ok_all else 2)' \
      > /usr/local/bin/rmo-check-holomotion-npz; \
    chmod +x /usr/local/bin/rmo-check-holomotion-npz

WORKDIR /workspace

CMD ["/bin/bash"]
