FROM php:8.4-fpm-trixie

ARG XDEBUG=xdebug-3.5.3
ARG APCU=apcu-5.1.28
ARG NEWRELIC=12.14.0.44
ARG NEWRELIC_KEY_FINGERPRINT=7F952A2DFAC77DB3AE9F8449B0B877AD4CF4D051

COPY entrypoint.sh /entrypoint.sh
COPY config/ /usr/local/etc/php/config/
COPY zz-docker.conf /usr/local/etc/php-fpm.d/zz-docker.conf
COPY docker/slack-alert.sh /usr/local/bin/slack-alert.sh

RUN apt-get update && apt-get install --no-install-recommends -y \
    libfreetype6-dev \
    libjpeg62-turbo-dev \
    libpng-dev \
    libwebp-dev \
    libmcrypt-dev \
    mariadb-client \
    libicu-dev \
    libxml2-dev \
    unzip \
    libzip-dev \
    git \
    ssh \
    jq \
    gnupg \
    libonig-dev \
    libpq-dev \
    librabbitmq-dev \
    supervisor \
    && curl -fsSL https://getcomposer.org/installer -o /tmp/composer-setup.php \
    && echo "$(curl -fsSL https://composer.github.io/installer.sig)  /tmp/composer-setup.php" | sha384sum -c - \
    && php /tmp/composer-setup.php --install-dir=/usr/local/bin --filename=composer \
    && docker-php-ext-install iconv pdo_mysql pdo_pgsql mbstring gettext exif intl zip opcache bcmath xml soap \
    && docker-php-ext-configure gd --with-freetype --with-webp --with-jpeg \
    && docker-php-ext-install -j$(nproc) gd \
    && pecl install ${XDEBUG} ${APCU} \
    && pecl install amqp \
    && docker-php-ext-enable xdebug apcu amqp \
    && chmod 755 /entrypoint.sh \
    && chmod 755 /usr/local/bin/slack-alert.sh \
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

RUN export GNUPGHOME="$(mktemp -d)" && \
    cd /tmp && \
    curl -fsSL https://download.newrelic.com/php_agent/NEWRELIC_TARBALL_4CF4D051.public -o newrelic.public && \
    [ "$(gpg --batch --with-colons --show-keys newrelic.public | awk -F: '/^fpr:/{print $10; exit}')" = "${NEWRELIC_KEY_FINGERPRINT}" ] && \
    gpg --batch --import newrelic.public && \
    curl -fsSLO "https://download.newrelic.com/php_agent/archive/${NEWRELIC}/newrelic-php5-${NEWRELIC}-linux.tar.gz" && \
    curl -fsSLO "https://download.newrelic.com/php_agent/archive/${NEWRELIC}/newrelic-php5-${NEWRELIC}-linux.tar.gz.asc" && \
    gpg --batch --verify newrelic-php5-${NEWRELIC}-linux.tar.gz.asc newrelic-php5-${NEWRELIC}-linux.tar.gz && \
    tar -zxf newrelic-php5-${NEWRELIC}-linux.tar.gz && \
    export NR_INSTALL_USE_CP_NOT_LN=1 && \
    export NR_INSTALL_SILENT=1 && \
    /tmp/newrelic-php5-*/newrelic-install install && \
    chown www-data:www-data -R /var/log/newrelic/ && \
    rm -rf /tmp/newrelic-php5-* /tmp/nrinstall* /tmp/newrelic.public "$GNUPGHOME"

ENTRYPOINT ["/entrypoint.sh"]
CMD ["php-fpm"]
