# syntax=docker/dockerfile:1
# check=error=true

# Note: This Dockerfile is heavily customized, due to the need to integrate
# the Rails application as an Apache module via Passenger Phusion, in order
# for the SAML attributes to be passed to the application from the Shibboleth
# service provider.

# Dockerfile for the generating the Rails application Docker image
#
# To build:
#
# docker build -t docker.lib.umd.edu/reciprocal-borrowing:<VERSION> -f Dockerfile .
#
# where <VERSION> is the Docker image version to create.
FROM httpd:2.4.69-trixie

# Make sure RUBY_VERSION matches the Ruby version in .ruby-version
ARG RUBY_VERSION=3.4.7

# Install Shibboleth SP
# "libsaml13" dependency is only needed for the security update to fix
# CVE-2026-145755 and can be removed once the base image provides
# v3.3.1-2+deb13u1 or later (see LIBITD-2782)
RUN apt-get update && apt-get install -y \
    libapache2-mod-shib \
    libsaml13 \
    && apt-get clean

# Install Ruby
RUN apt-get update && apt-get install -y \
    wget \
    ruby-build \
    libyaml-dev \
    && apt-get clean

RUN cd ~ && \
   wget https://cache.ruby-lang.org/pub/ruby/3.4/ruby-${RUBY_VERSION}.tar.gz && \
   tar -xvzf ruby-${RUBY_VERSION}.tar.gz && \
   cd ruby-${RUBY_VERSION} && \
   ./configure && \
   make && \
   make install

# Install Phusion Passenger
RUN apt-get update && apt-get install -y \
    dirmngr \
    gnupg \
    apt-transport-https \
    ca-certificates \
    curl && \
    curl https://oss-binaries.phusionpassenger.com/auto-software-signing-gpg-key-2025.txt | gpg --dearmor | tee /etc/apt/trusted.gpg.d/phusion.gpg >/dev/null && \
    sh -c 'echo deb https://oss-binaries.phusionpassenger.com/apt/passenger bullseye main > /etc/apt/sources.list.d/passenger.list' && \
    apt-get clean

RUN apt-get install -y libapache2-mod-passenger

RUN gem install --no-document passenger

RUN a2enmod passenger
RUN a2enmod remoteip

# Create a user for the web app.
RUN addgroup --gid 9999 app && \
    adduser --uid 9999 --gid 9999 --disabled-password --gecos "Application" app && \
    usermod -L app

# Create an /apps/borrow directory
RUN mkdir -p /apps/borrow && \
    chown --recursive app:app /apps

ENV RAILS_ENV=production

COPY --chown=app:app Gemfile Gemfile.lock /apps/borrow/reciprocal-borrowing/

# Copy the Reciprocal Borrowing source code
COPY  --chown=app:app . /apps/borrow/reciprocal-borrowing

# Copy application start script
COPY --chown=app:app docker_config/app_start.sh /apps/borrow

# Create directory to hold the Shibboleth certificates
RUN mkdir -p /apps/borrow/certs

ARG NODE_VERSION=24
ARG YARN_VERSION=1.22.22
ARG BUNDLER_VERSION=2.4.17

# Install Node and Yarn
RUN curl -fsSL https://deb.nodesource.com/setup_${NODE_VERSION}.x | bash - && \
    apt-get update && \
    # Install nodejs (v24.x from NodeSource)
    apt-get install -y nodejs && \
    # Clean up apt lists to keep image size small
    apt-get clean && \
    rm -rf /var/lib/apt/lists/* && \
    # Install a specific version of Yarn globally using npm
    npm install -g yarn@${YARN_VERSION}

RUN cd /apps/borrow/reciprocal-borrowing && \
    gem install bundler --version ${BUNDLER_VERSION} && \
    bundle config set --local without 'development,test' && \
    bundle config set --local path 'vendor/bundle' && \
    bundle install

RUN  cd /apps/borrow/reciprocal-borrowing && \
     yarn install

ENV RAILS_RELATIVE_URL_ROOT=/
ENV SCRIPT_NAME=/

# Precompiling assets for production without requiring secret RAILS_MASTER_KEY
RUN cd /apps/borrow/reciprocal-borrowing && \
    SECRET_KEY_BASE_DUMMY=1 ./bin/rails assets:precompile && \
    cd ..

# Expose port 3000 to the Docker host, so we can access it
# from the outside.
EXPOSE 3000

# The main command to run when the container starts.
CMD ["/apps/borrow/app_start.sh"]
