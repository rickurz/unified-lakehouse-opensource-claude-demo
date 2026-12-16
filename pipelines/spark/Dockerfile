# Imagem dos jobs Spark: base oficial fixada no versions.lock.yaml (--build-arg), runtime do Iceberg
# e jobs. Os jars são baixados e conferidos por scripts/images/build.sh (lista em jars.sha256).
#
# A base tem CVEs críticas com correção, e o gate de imagens próprias (security.md) as bloqueia:
#   netty 4.2.7     trocado pela última patch da mesma série (só os módulos e o SO que o Spark usa);
#   derby           só serve ao metastore Hive embutido, que os jobs não usam;
#   connect-repl    cliente interativo Scala, com netty embutido;
#   linux-libc-dev  cabeçalhos de compilação, trazidos pelo python3-pip.
ARG SPARK_IMAGE
FROM ${SPARK_IMAGE}
USER root
RUN apt-get purge -y --auto-remove python3-pip linux-libc-dev \
    && rm -rf /opt/spark/examples /opt/spark/jars/connect-repl \
    && rm -f /opt/spark/jars/netty-*.jar /opt/spark/jars/derby*.jar \
    && python3 --version
COPY .jars/ /opt/spark/jars/
COPY jobs/ /opt/lakehouse/jobs/
RUN chmod -R a+rX /opt/spark/jars /opt/lakehouse
USER 185:185
