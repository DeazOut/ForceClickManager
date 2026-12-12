-- Сборка Force Click Manager без Терминала: запускает scripts/install.sh и пишет журнал в install.log рядом с проектом.
do shell script "cd ~/Documents/ForceClickManager && nohup /bin/sh scripts/install.sh > install.log 2>&1 &"
