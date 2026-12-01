# Fixture of tests/config-contract.sh: the build stage of the image, which
# starts as root, with the directories that the generator writes owned by an
# unprivileged user, so the real generator runs without root rights.
ARG BUILDER
FROM ${BUILDER}
USER root
RUN mkdir -p /etc/bind \
    && chown -R somebody /build /etc/bind /var/bind /var/run/named /run/bind
USER somebody
