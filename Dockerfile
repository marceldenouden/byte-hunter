# The default for docker build without Compose; docker-compose.yml chooses the image itself
ARG IMAGE=containers.intersystems.com/intersystems/irishealth-community:2026.1
FROM $IMAGE

USER root
        
WORKDIR /opt/irisbuild
RUN chown ${ISC_PACKAGE_MGRUSER}:${ISC_PACKAGE_IRISGROUP} /opt/irisbuild
USER ${ISC_PACKAGE_MGRUSER}

#COPY  Installer.cls .
COPY  src src
COPY  web web
COPY  tests tests
COPY module.xml module.xml
COPY iris.script iris.script
#COPY --chown=irisowner:irisowner iris.key /usr/irissys/mgr/iris2.key
#COPY --chown=irisowner:irisowner iris3.key /usr/irissys/mgr/iris3.key
#COPY iris.key /usr/irissys/mgr/iris.key

RUN iris start IRIS \
	&& iris session IRIS < iris.script \
    && iris stop IRIS quietly
