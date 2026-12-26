@echo off
setlocal
cd /d "%~dp0"
echo Lapinou V4.12.2 - Essai isole, sans installation ni livraison.
echo Un depot temporaire sera utilise. Aucune mission existante ne sera reprise.
echo Attendez que Qwen soit disponible. Le test peut prendre plusieurs minutes.
echo.
choice /C 123Q /N /M "1 Simulation   2 Qwen + Ubuntu   3 Essai 8 heures   Q Quitter "
set "mode=%errorlevel%"
if "%mode%"=="1" goto simulation
if "%mode%"=="2" goto real
if "%mode%"=="3" goto overnight
exit /b
:simulation
set "options="
goto run
:real
set "options=--real"
goto run
:overnight
set "options=--real --hours 8"
:run
if not exist "tests\Validation412.py" goto missing
if not exist "bridge\project_resume.py" goto missing
set "log=Essai-4122-%RANDOM%-%RANDOM%.log"
echo Le journal est dans %log%. Garder cette fenetre ouverte.
py -3.12 -I -B -u tests\Validation412.py %options% >"%log%" 2>&1
if errorlevel 1 goto failed
type "%log%"
echo ESSAI TERMINE - option %mode%. Aucun changement de passerelle.
goto finish
:failed
type "%log%"
echo ECHEC - conserver le journal. Verifier Python 3.12, Git et les outils locaux.
goto finish
:missing
echo Extraire toute l'archive avant de lancer cet essai.
:finish
pause
