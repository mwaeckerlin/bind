FROM python:3.12-slim
# the test runner is an unprivileged user: it owns the directory that pytest
# writes its cache to
RUN useradd --uid 10001 --create-home tester \
    && mkdir /tests \
    && chown tester /tests
WORKDIR /tests
COPY requirements.txt ./
RUN pip install --no-cache-dir -r requirements.txt
COPY --chown=tester . .
USER tester
