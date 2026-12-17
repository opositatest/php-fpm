FROM php:8.4-fpm-trixie AS ext-builder

ARG APCU=apcu-5.1.28

RUN apt-get update && apt-get install --no-install-recommends -y \
    libfreetype6-dev \
    libjpeg62-turbo-dev \
    libpng-dev \
    libwebp-dev \
    libicu-dev \
    libxml2-dev \
    libzip-dev \
    libonig-dev \
    libpq-dev \
    librabbitmq-dev \
    && docker-php-ext-install iconv pdo_mysql pdo_pgsql mbstring gettext exif intl zip opcache bcmath xml soap \
    && docker-php-ext-configure gd --with-freetype --with-webp --with-jpeg \
    && docker-php-ext-install -j$(nproc) gd \
    && pecl install ${APCU} \
    && pecl install amqp \
    && docker-php-ext-enable apcu amqp \
    && find /usr/local/lib/php/extensions -name '*.so' -exec ldd {} \; \
        | awk '/=>/ { so = $(NF-1); if (index(so, "/usr/local/") == 1) { next }; gsub("^/(usr/)?", "", so); print so }' \
        | sort -u \
        | xargs -r dpkg-query --search \
        | cut -d: -f1 \
        | sort -u > /runtime-packages.txt


FROM ext-builder AS xdebug-builder

ARG XDEBUG=xdebug-3.5.3

RUN pecl install ${XDEBUG} && docker-php-ext-enable xdebug


FROM php:8.4-fpm-trixie AS newrelic-download

ARG NEWRELIC=12.15.0.45
ARG NEWRELIC_KEY_FINGERPRINT=7F952A2DFAC77DB3AE9F8449B0B877AD4CF4D051

RUN apt-get update && apt-get install --no-install-recommends -y gnupg

RUN export GNUPGHOME="$(mktemp -d)" && \
    mkdir /newrelic && cd /newrelic && \
    curl -fsSL https://download.newrelic.com/php_agent/NEWRELIC_TARBALL_4CF4D051.public -o newrelic.public && \
    [ "$(gpg --batch --with-colons --show-keys newrelic.public | awk -F: '/^fpr:/{print $10; exit}')" = "${NEWRELIC_KEY_FINGERPRINT}" ] && \
    gpg --batch --import newrelic.public && \
    curl -fsSLO "https://download.newrelic.com/php_agent/archive/${NEWRELIC}/newrelic-php5-${NEWRELIC}-linux.tar.gz" && \
    curl -fsSLO "https://download.newrelic.com/php_agent/archive/${NEWRELIC}/newrelic-php5-${NEWRELIC}-linux.tar.gz.asc" && \
    gpg --batch --verify newrelic-php5-${NEWRELIC}-linux.tar.gz.asc newrelic-php5-${NEWRELIC}-linux.tar.gz && \
    tar -zxf newrelic-php5-${NEWRELIC}-linux.tar.gz


FROM php:8.4-fpm-trixie AS runtime

COPY --from=ext-builder /usr/local/lib/php/extensions/ /usr/local/lib/php/extensions/
COPY --from=ext-builder /usr/local/etc/php/conf.d/ /usr/local/etc/php/conf.d/
COPY --from=ext-builder /runtime-packages.txt /tmp/runtime-packages.txt

COPY entrypoint.sh /entrypoint.sh
COPY config/ /usr/local/etc/php/config/
COPY zz-docker.conf /usr/local/etc/php-fpm.d/zz-docker.conf
COPY docker/slack-alert.sh /usr/local/bin/slack-alert.sh

RUN apt-get update && apt-get install --no-install-recommends -y \
    $(cat /tmp/runtime-packages.txt) \
    jq \
    supervisor \
    && chmod 755 /entrypoint.sh \
    && chmod 755 /usr/local/bin/slack-alert.sh \
    && apt-get clean && rm -rf /var/lib/apt/lists/* /tmp/* /var/tmp/*

RUN --mount=type=bind,from=newrelic-download,source=/newrelic,target=/tmp/newrelic,rw \
    export NR_INSTALL_USE_CP_NOT_LN=1 NR_INSTALL_SILENT=1 && \
    /tmp/newrelic/newrelic-php5-*/newrelic-install install && \
    chown www-data:www-data -R /var/log/newrelic/ && \
    rm -rf /tmp/nrinstall*

ENTRYPOINT ["/entrypoint.sh"]
CMD ["php-fpm"]


FROM runtime AS build

COPY --from=xdebug-builder /usr/local/lib/php/extensions/ /usr/local/lib/php/extensions/
COPY --from=xdebug-builder /usr/local/etc/php/conf.d/docker-php-ext-xdebug.ini /usr/local/etc/php/conf.d/docker-php-ext-xdebug.ini

RUN apt-get update && apt-get install --no-install-recommends -y \
    git \
    gnupg \
    mariadb-client \
    ssh \
    unzip \
    && curl -fsSL https://getcomposer.org/installer -o /tmp/composer-setup.php \
    && echo "$(curl -fsSL https://composer.github.io/installer.sig)  /tmp/composer-setup.php" | sha384sum -c - \
    && php /tmp/composer-setup.php --install-dir=/usr/local/bin --filename=composer \
    && apt-get clean && rm -rf /var/lib/apt/lists/* /tmp/* /var/tmp/*

COPY docker/aws-cli.asc /tmp/aws-cli.asc

RUN export GNUPGHOME="$(mktemp -d)" && \
    cd /tmp && \
    gpg --batch --import aws-cli.asc && \
    curl -fsSLO "https://awscli.amazonaws.com/awscli-exe-linux-$(uname -m).zip" && \
    curl -fsSLO "https://awscli.amazonaws.com/awscli-exe-linux-$(uname -m).zip.sig" && \
    gpg --batch --verify awscli-exe-linux-*.zip.sig awscli-exe-linux-*.zip && \
    unzip -q awscli-exe-linux-*.zip && \
    ./aws/install && \
    aws --version && \
    rm -rf /tmp/aws /tmp/awscli-exe-linux-* /tmp/aws-cli.asc "$GNUPGHOME"
