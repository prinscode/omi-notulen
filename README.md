# Omi Notulen

Android-app in Flutter met een Kotlin-service die direct Bluetooth-audio van een Omi leest. De app is bedoeld voor één gebruiker op het Tailscale-netwerk van de geïnstalleerde server.

## Uiterlijk

Kies onder **Instellingen → Thema** voor **Systeem**, **Licht** of **Donker**. De app volgt standaard de Android-instelling. Je keuze geldt meteen en blijft op je telefoon bewaard.

Open in een vergadering het menu **⋮** om de titel te wijzigen, opnieuw notulen te maken of de vergadering te verwijderen. Verwijderen vraagt altijd om bevestiging.

## API-sleutels en modelkeuze

- Ga naar **Instellingen → Modellen en API-sleutels → API-sleutel toevoegen**. Kies de aanbieder, geef de sleutel een herkenbare naam zoals Werk of Privé en plak de sleutel in het afgeschermde veld. Tik op een bestaande naam om de sleutel te vervangen of te verwijderen. Je bestaande DeepSeek-sleutel blijft werken.
- Kies **Standaardmodellen** voor vaste voorkeuren. Met **Modellen voor deze opname** kies je één keer andere modellen, ook als je daarna via de wearable start. De app legt de keuze bij de start vast.
- **Audio naar tekst** gebruikt standaard Whisper small op de VPS. Bij [OpenAI](https://developers.openai.com/api/docs/guides/speech-to-text) of [Groq](https://console.groq.com/docs/speech-to-text) stuurt de VPS de spraak naar de gekozen dienst. Bij GPT Transcribe zijn tijdcodes per fragment van ongeveer 30 seconden. Groq levert tijdcodes per tekstsegment.
- Voor notulen en chat kun je kiezen uit [DeepSeek](https://api-docs.deepseek.com/quick_start/pricing), [OpenAI](https://developers.openai.com/api/reference/resources/chat/subresources/completions/methods/create) en [Gemini](https://ai.google.dev/gemini-api/docs/openai). Externe API’s kunnen geld kosten. Kies **Alleen transcript** om het transcript niet automatisch voor notulen te versturen.
- Tik bij een bestaande opname op **Modellen** voor nieuwe notulen uit dezelfde tekst. Zolang de audio nog beschikbaar is, kun je ook **Audio opnieuw uitschrijven** aanzetten. Bij een nieuw transcript vervallen eerdere handmatige correcties. Maak eventueel eerst een kopie. Als de gekozen sleutel ontbreekt, stopt die verwerkingsstap.

## Chat

Open **Chat → Bronnen kiezen** of tik bij een vergadering op **Stel een vraag**. Kies één of meer opnamen en/of eerder opgeslagen AI-chats uit Omi Notulen. Kies het chatmodel bovenaan en verstuur je vraag. Een andere modelkeuze geldt voor de volgende vraag. De aanbieder ontvangt dan ook de gekozen bronnen en het gesprek tot nu toe.

Een opname levert de titel en transcripttekst met tijdcodes. Een chat als bron levert de vragen en antwoorden, zonder de onderliggende transcripties. De app stuurt geen privénotities mee. Controleer bij belangrijke antwoorden de genoemde bron. Bij te veel tekst kun je een nieuwe chat met minder bronnen starten.

De geschiedenis staat op de telefoon. Via het klokje kun je een chat hervatten of verwijderen. Via het plusje begin je met nieuwe bronnen. Verwijder je een bron, dan verwijdert de app na bevestiging ook de chats die daarvan afhangen.

## Eerste opname

1. Zet Tailscale aan op de telefoon. Open Instellingen in Omi Notulen en controleer de transcriptieserver. Voeg desgewenst een API-sleutel toe. De eerste verwerking controleert of de sleutel werkt. Zonder sleutel blijft lokale transcriptie beschikbaar.
2. Verbreek zo nodig de verbinding in de officiële Omi-app. Houd je Omi bij je telefoon, tik op Omi verbinden en geef toegang tot apparaten in de buurt en meldingen. Op oudere Android-versies is ook locatietoegang nodig.
3. Start zodra de app audio ontvangt. Test eerst een korte opname met Nederlandse en Engelse zinnen, pauzeer en markeer een passage. Controleer na Stop ook of de wearable zelfstandig opneemt. De app bestuurt uitsluitend de audio die ze ontvangt.
4. Houd Tailscale actief. De app uploadt via HTTPS in hervatbare delen van 1 MiB. Android plant deze taken in, dus bij energiebesparing kan de verwerking later starten. Open de vergadering om de status te zien.
5. Tik op een tijdcode of afspraak om terug te luisteren. Een correctie start het maken van nieuwe notulen. Controleer namen, bedragen en datums voordat je de tekst deelt.

## Starten en stoppen met de Omi-knop

Verbind de Omi in de app. Zodra de app meldt dat je met de knop kunt starten, kun je ook met vergrendeld scherm één keer kort drukken. De Android-melding verandert dan in **Opname loopt**. Een ingevulde titel gaat mee. Als het titelveld leeg is, kiest het notulenmodel later een titel als je notulen laat maken.

- **Eén korte druk** start de opname of markeert een moment als je al opneemt. Tijdens een pauze heeft één druk geen effect.
- **Twee keer snel drukken** stopt de opname in Omi Notulen, ook tijdens een pauze. De app slaat de opname op en zet die klaar voor verwerking. Zonder actieve opname heeft een dubbelklik geen effect.
- Na een dubbelklik negeert de app één seconde lang een losse druk. Zo start je met een derde druk niet per ongeluk een nieuwe opname.
- **Stop opname** blijft beschikbaar in de app en de Android-melding.

De Omi blijft ingeschakeld. Zolang de telefoon een audiosignaal en knopmeldingen van de Omi kan ontvangen, blijft de verbinding beschikbaar voor een volgende opname. Dit kost batterij. Kies **Loskoppelen** als je klaar bent. Bij een verbroken verbinding of afgesloten Bluetooth-service kan de app geen knopdruk ontvangen.

## Momenten en privénotities

- Tik tijdens het opnemen op **Markeer** in de app of op de opnamemelding. Android kan de melding ook op het vergrendelscherm tonen, afhankelijk van je instellingen. Als de app aangeeft dat de Omi-knop beschikbaar is, kun je ook eenmaal kort op de wearable drukken. De teller geeft aan hoeveel markeringen zijn opgeslagen.
- Tik op een markering om **Belangrijk**, **Besluit**, **Actiepunt** of **Vraag** te kiezen en eventueel een privénotitie te schrijven. Met **Privénotitie toevoegen** kun je ook zonder markering iets opschrijven. Het tijdstip wordt vastgelegd bij het openen van het invoerveld.
- Open na de vergadering **Momenten**. Bij een markering kun je vanaf maximaal 30 seconden ervoor tot 30 seconden erna luisteren. **Bekijk fragment** toont de transcriptpassages die dat tijdvak overlappen. Na het opruimen van de audio blijven de tekst, markeringen en notities beschikbaar.
- De inhoud van privénotities en de gekozen categorieën blijven op de telefoon. De server ontvangt de tijdstippen van markeringen en gebruikt die om de bijbehorende passages aan te wijzen in het transcript voor het gekozen notulenmodel.

## Automatische notulen

Laat de titel bij de start leeg voor een automatische titel. Een titel die je zelf invoert of wijzigt blijft behouden. Onder **Notulen → Hoofdstukken** kun je een onderwerp uitklappen om de tekst te lezen of op het afspeelicoon tikken om te luisteren. Bij oudere vergaderingen kun je via het menu **Nieuwe notulen maken** kiezen om hoofdstukken en samenvattingen van markeringen te laten toevoegen. Kies het model dat de nieuwe notulen mag maken.

## Het volledige transcript gebruiken

Open de vergadering en kies **Transcript**. Beide knoppen gebruiken alle passages met tijdcodes, ook als je zoekt. De notulen en privénotities worden niet toegevoegd.

- **Volledig transcript kopiëren** zet de tekst op het Android-klembord.
- **Open in ChatGPT** kopieert de tekst en biedt hem via Android aan de ChatGPT-app aan. Als het invoerveld leeg is, kies je **Plakken**. Controleer de tekst voordat je deze verstuurt. Zonder de app opent de ChatGPT-website. De transcripttekst gaat nooit mee in de URL.
- Als Android de volledige tekst niet op het klembord kan zetten, biedt de app een tekstbestand aan om te delen.

## Als de Omi kort blauw wordt en daarna rood

Houd het opnamescherm open en tik één keer op **Omi verbinden**. De knop verandert tijdens het zoeken in **Verbinding annuleren**. Bij een fout probeert de app het één keer opnieuw met extra wachttijd en zonder zelf een grotere Bluetooth-pakketgrootte te vragen. Tijdens een lopende opname blijft de app opnieuw verbinden.

Als beide pogingen mislukken, noteer dan de volledige melding boven de timer, inclusief de eventuele GATT-code. **Audiodienst zoeken** betekent dat de telefoon nog controleert welke functies de wearable biedt. **Audioformaat lezen** en **Audiostream inschakelen** zijn de volgende stappen. Bij **Geen audio** is de verbinding opgezet en wacht de app op geluid. Controleer dan ook of de microfoon op de Omi gedempt is.

## Lokale configuratie

Zet de volledige Tailscale-hostnaam van de VPS in `android/omi-host.local`, zonder protocol of poort. Gradle leest dit bestand bij het bouwen. Zonder dit bestand gebruikt de app het onbereikbare adres `omi.invalid`. Het servicevoorbeeld gaat uit van `/opt/omi-notulen/server`. Pas het pad en de gebruiker aan voordat je de systemd-unit installeert.

## Techniek en beheer

- De opname loopt via een Android-voorgrondservice. De audiobestanden staan in interne appopslag, met de standaard beveiliging van Android. Er is geen extra bestandsencryptielaag. De golf onder de timer toont het relatieve geluidsniveau van de Omi, al vóór de start van een opname. De app decodeert hiervoor Opus met Android MediaCodec en meet de sterkte van het audiosignaal in vensters van 10 ms. De meter reageert ook op PCM en µ-law. De voorvertoning bewaart geen audio en gebruikt de telefoonmicrofoon niet.
- Ogg Opus (20, 21), PCM (0, 1) en µ-law (10, 11) worden in Audio.kt verwerkt. BLE-pakketverlies wordt als onderbreking geregistreerd. De app synchroniseert geen offline geheugen van de wearable.
- De server draait als omi-notulen.service met de virtuele omgeving in server/.venv. Alleen Tailscale Serve op 8443 geeft toegang tot de lokale HTTP-poort 18736. De login moet overeenkomen met server/data/login. De bestaande DeepSeek-sleutel staat op de VPS in server/data/key. Andere sleutels staan in afzonderlijke bestanden in server/data met alleen lees- en schrijfrechten voor de eigenaar. De telefoon bewaart de namen, modelkeuzes en account-ID’s. Verplaats de projectmap niet zonder de systemd-unit aan te passen.
- Whisper small draait lokaal met twee CPU-threads. Tijdelijke serverdata verdwijnen na ontvangst of bij de periodieke opschoning na 24 uur. Op de telefoon wordt zeven dagen na geslaagde transcriptie bij de eerstvolgende archiefcontrole de audio verwijderd. Verwijder vergaderingen in het archief om de tekst op te ruimen.
- De definitie van de service, vastgezette Python-versies en tests staan in server. Controleer de status met systemctl status omi-notulen.service en tailscale serve status. De servertests lezen de hostnaam uit Tailscale.
- Gebruik flutter test, flutter analyze --no-pub lib test en vanuit server de opdracht .venv/bin/python -m unittest. De integratietest smoke.py is uitsluitend voor de testfase zonder actieve DeepSeek-sleutel. Gebruik met de bestaande configuratie smoke_models.py met een kort synthetisch audiobestand voor een controle zonder externe API-aanroepen.

Na het compileren van de Kotlin-code kun je `test/native/LinkSetupCheck.java` met de Kotlin-stdlib en de gecompileerde klassen op het classpath uitvoeren. De test simuleert onder meer ontbrekende en dubbele Bluetooth-antwoorden.

De fysieke Omi en de herkenning van taalwissels in een echte vergadering moeten in de praktijk worden beproefd. Automatische sprekeridentificatie en live ondertiteling vallen buiten deze versie.
