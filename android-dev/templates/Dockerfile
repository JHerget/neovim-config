FROM gradle:9.4.1-jdk21

USER root
ENV ANDROID_HOME=/opt/android-sdk

RUN mkdir -p "$ANDROID_HOME/cmdline-tools" \
    && curl -fsSL --retry 3 https://dl.google.com/android/repository/commandlinetools-linux-13114758_latest.zip -o /tmp/android-tools.zip \
    && unzip -q /tmp/android-tools.zip -d "$ANDROID_HOME/cmdline-tools" \
    && mv "$ANDROID_HOME/cmdline-tools/cmdline-tools" "$ANDROID_HOME/cmdline-tools/latest" \
    && rm /tmp/android-tools.zip

RUN cd "$ANDROID_HOME/cmdline-tools/latest/bin" \
    && yes | ./sdkmanager --licenses >/dev/null \
    && ./sdkmanager 'platforms;android-37.0' 'build-tools;36.0.0'
