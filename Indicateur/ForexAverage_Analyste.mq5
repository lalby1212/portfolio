//+------------------------------------------------------------------+
//|                                       ForexAverage_Analyste.mq5  |
//|  L'Analyste : lit la paire du graphique comme un trader qui a    |
//|  les 28 paires sous les yeux.                                    |
//|  5 groupes de règles classiques (Tendance, Momentum, Force des   |
//|  devises, Corrélation, Niveaux et place) × 4 UT (H4 H1 M15 M5),  |
//|  le profil des groupes donne le verdict, et le VETO de           |
//|  corrélation passe avant tout calcul.                            |
//|  Conviction = part des règles classiques d'accord avec la        |
//|  continuation. Ce n'est PAS une probabilité.                     |
//|  Indicateur d'observation : il ne passe aucun ordre.             |
//+------------------------------------------------------------------+
#property copyright "Forex Average LLC"
#property version   "2.20"
#property description "L'Analyste : 5 groupes de règles × 4 UT, paires sœurs traduites et veto de corrélation."
#property description "Conviction = règles classiques d'accord, pas une probabilité. Observation seulement : aucun ordre."
#property indicator_chart_window
#property indicator_buffers 0
#property indicator_plots   0

#include <Generic\HashMap.mqh>
#include <ForexAverage_Levels.mqh>   // v2.08 : niveaux communs (jour, semaine, mois) pour les zones de décision

enum ENUM_SRV_OFFSET
  {
   SRV_EET_US = 0,   // GMT+2 l'hiver, GMT+3 l'été (la plupart des courtiers)
   SRV_AUTO   = 1,   // Automatique (heure du serveur − heure GMT)
   SRV_MANUAL = 2    // Décalage fixe saisi ci-dessous
  };

input group "=== Symboles et heure ==="
input string          InpSymbolPrefix = "";          // Préfixe des symboles du courtier
input string          InpSymbolSuffix = "";          // Suffixe des symboles (vide = détection auto)
input ENUM_SRV_OFFSET InpSrvOffset    = SRV_EET_US;  // Décalage GMT du serveur
input int             InpSrvGmtHours  = 2;           // Décalage fixe en heures (si « manuel »)

input group "=== Poids des groupes (conviction) ==="
input double InpWTrend  = 2.0;   // Tendance
input double InpWMom    = 1.0;   // Momentum
input double InpWForce  = 2.0;   // Force des devises
input double InpWCorr   = 2.0;   // Corrélation
input double InpWLevel  = 1.5;   // Niveaux et place

input group "=== Tendance et Dow ==="
input int    InpMaPer       = 50;    // Moyenne mobile exponentielle (période)
input int    InpMaSlopeBars = 5;     // Pente de la MM : comparée à N bougies avant
input int    InpSwingBars   = 2;     // Fractale : bougies de chaque côté d'un sommet ou d'un creux
input double InpSwingMinAtr = 0.5;   // Sommet / creux gardé s'il s'écarte d'au moins (ATR) du précédent

input group "=== Momentum ==="
input int    InpMacdFast = 12;       // MACD rapide
input int    InpMacdSlow = 26;       // MACD lente
input int    InpMacdSig  = 9;        // MACD signal
input double InpBodyPct  = 50;       // Bougie forte : corps ≥ (% de sa hauteur)

input group "=== Force et corrélation ==="
input int    InpCampMin   = 30;      // Camp stable : places tenues depuis au moins (minutes)
input int    InpSisterMin = 4;       // « Partout » : au moins N paires sœurs sur 6
input double InpVetoAtr   = 0.3;     // Signal : la sœur doit avoir réagi d'au moins (ATR M15) depuis le niveau
input int    InpVetoBars  = 6;       // Signal : niveau touché dans les N dernières bougies M5

input group "=== Niveaux et place ==="
input double InpWallAtr    = 0.3;    // « Sur le niveau » : à moins de (ATR M15)
input double InpNextAtr    = 0.5;    // Place suffisante : prochain niveau à au moins (ATR M15)
input double InpAdrMax     = 70;     // Journée épuisée au-delà de (% de l'ADR)
input int    InpAdrDays    = 15;     // ADR : jours ouvrables
input double InpWickPct    = 50;     // Mèche de rejet : ≥ (% de la bougie)
input double InpImpulseAtr = 1.0;    // Impulsion minimale pour parler de repli (ATR M15)

input group "=== Affichage ==="
input int    InpPanelX     = 12;     // Position X (pixels depuis la gauche)
input int    InpPanelY     = 30;     // Position Y (pixels depuis le haut)
input int    InpPanelScale = 100;    // Taille du panneau en % (70 à 150)
input bool   InpStartFull   = false; // Ouvrir sur le panneau complet (sinon : l'essentiel)
input bool   InpStartDetail = false; // Ouvrir sur le détail des règles (« Pourquoi ? »)
input int    InpTextFix     = 0;     // Mesure des textes en % (0 = automatique selon l'écran)

input group "=== Alertes de l'Analyste (carte sur le graphique) ==="
input bool   InpAlertOn      = true;          // Alerter quand le verdict change
input int    InpAlertConfirm = 20;            // Le nouveau verdict doit tenir (secondes) avant l'alerte
input string InpSoundVeto    = "alert2.wav";  // Son du signal de corrélation (vide = aucun)
input string InpSoundChange  = "news.wav";    // Son d'un changement de verdict / veto levé (vide = aucun)
input int    InpToastSec     = 0;             // Fermer la carte après (secondes, 0 = reste jusqu'au clic)
input bool   InpAlertPush    = false;         // Notification sur le téléphone (MetaQuotes ID requis)

input group "=== Trendline de la correction (M5) ==="
input bool   InpTLShow     = true;   // Lignes visibles au premier lancement (ensuite : bouton « Lignes »)
input double InpTLRetrMin  = 30;     // Correction minimale (% de l'impulsion depuis l'ouverture)
input double InpTLRetrMax  = 61.8;   // Correction maximale (%)
input double InpTLMinRR    = 1.5;    // Rapport gain / risque minimal pour une entrée valide
input bool   InpTLAlert    = true;   // Carte d'alerte à la cassure valide
input color  InpTLColor    = clrGold; // Couleur de la trendline de la correction
input bool   InpTLTrend    = true;   // Tracer aussi les trendlines de tendance H1 et M15 (pour / contre)
input color  InpTLPro      = clrMediumSeaGreen; // Couleur : la ligne va dans le sens de notre idée
input color  InpTLCon      = clrTomato;         // Couleur : la ligne va contre notre idée

input group "=== Plan de trade (observation : aucun ordre) ==="
input bool   InpPlanShow    = true;  // Calculer et tracer le plan (stop, TP1, TP2, lot)
input double InpRiskPct     = 0.5;   // Risque par trade (% du solde) pour le calcul du lot
input double InpStopBuffer  = 2.0;   // Stop : pips au-delà de la structure
input double InpStopMinAtr  = 1.5;   // Stop : distance minimale (ATR M15)
input double InpTP1Part     = 50;    // Part à sortir au TP1 (%, affichage)
input double InpPlanMinRR   = 1.0;   // TP1 : gain / risque minimal, sinon « pas de place »

input group "=== Zone de correction probable ==="
input bool   InpZoneShow    = true;  // Calculer et tracer la zone de correction (momentum + divergence)
input double InpZoneConfAtr = 0.3;   // Confluence : niveau à moins de (ATR M15) de la zone
input color  InpZoneColor   = C'0x3A,0x2C,0x0E'; // Couleur de la zone sur le graphique
input bool   InpTenueShow   = true;  // Lecture du niveau clé derrière le prix (confluence, divergence, famille)
input int    InpPanelWidth  = 700;   // Largeur du panneau (580 = ancienne largeur)
input bool   InpGaugeShow   = true;  // Continuation / retournement pour la forte et la faible (signaux testés)
input bool   InpDepthShow   = true;  // Profondeur probable de la correction (1er niveau / 2e / 3e)
input bool   InpGroupShow   = true;  // Règle du groupe : la première paire du groupe qui réagit sur son niveau donne le sens
input double InpGrpArriveAtr = 0.3;  // Groupe : « sur le niveau » à moins de (ATR M15)
input double InpGrpAwayAtr   = 1.0;  // Groupe : vrai retour = le prix venait d'au moins (ATR M15)
input double InpGrpHoldAtr   = 1.0;  // Groupe : « a tenu » = repart de (ATR M15) dans le sens
input double InpGrpBreakAtr  = 0.6;  // Groupe : « a cédé » = passe (ATR M15) derrière le niveau
input int    InpGrpWindow    = 24;   // Groupe : réactions des N dernières bougies M5 (24 = 2 h)
input int    InpFamilyBars  = 12;    // Famille : mouvement des sœurs sur les N dernières bougies M5 (12 = 1 h)

input group "=== Zones d'entrée sur le graphique (v2.09) ==="
input bool   InpZones       = true;  // Colorier : vert = zone où l'on peut entrer, rouge = on n'entre pas
input int    InpZoneTint    = 22;    // Intensité de la couleur en % (10 = très pâle, 40 = marquée)
input double InpZoneHalf    = 0.3;   // Demi-largeur d'une zone verte (ATR M15 de part et d'autre du niveau)
input bool   InpZPivots     = true;  // Zones vertes : pivots P, R1-R3, S1-S3
input bool   InpZVeille     = true;  // Zones vertes : H veille, B veille
input bool   InpZOuvSem     = true;  // Zones vertes : ouverture de la semaine
input bool   InpZOuvMois    = true;  // Zones vertes : ouverture du mois
input bool   InpZOuvJour    = false; // Zones vertes : ouverture du jour
input bool   InpZWeek       = true;  // Zones vertes : PWH, PWL
input bool   InpZMonth      = false; // Zones vertes : PMH, PML, clôture du mois

input group "=== Lien avec ForexAverage Fondamental ==="
input bool   InpUseFond     = true;  // Lire le Fondamental (s'il tourne sur un autre graphique)
input int    InpNewsBefore  = 60;    // Fenêtre de risque : minutes avant une annonce forte
input int    InpNewsAfter   = 30;    // Fenêtre de risque : minutes après

input group "=== Moteur des trendlines ==="
input double InpPivAtr     = 1.0;    // Pivot H1/M15 : retournement minimal (ATR de l'UT)
input double InpPivAtrCorr = 0.7;    // Pivot de la correction M5 : retournement minimal (ATR M5)
input double InpTouchAtr   = 0.25;   // Contact : pivot à moins de (ATR) de la ligne
input double InpCrossAtr   = 0.10;   // Une clôture au-delà de (ATR) traverse la ligne
input double InpBreakAtr   = 0.20;   // Cassure confirmée : clôture au-delà de (ATR)
input int    InpRecentBars = 12;     // Cassures suivies : dans les N dernières bougies de l'UT
input int    InpPivMax     = 10;     // Pivots étudiés par type (les plus récents)

//==================================================================
//  COULEURS ET POLICES (mêmes que Pivots)
//==================================================================
#define C_BG         C'0x0F,0x13,0x1A'
#define C_HEAD       C'0x15,0x1A,0x22'
#define C_LINE       C'0x26,0x2D,0x38'
#define C_CTL        C'0x2F,0x37,0x44'
#define C_CELL       C'0x1A,0x20,0x2A'
#define C_T1         C'0xE8,0xEC,0xF2'
#define C_T2         C'0x9A,0xA4,0xB2'
#define C_T3         C'0x7A,0x84,0x94'
#define C_T4         C'0x4A,0x52,0x60'
#define C_BULL       C'0x22,0xC3,0x8E'
#define C_BULL_BG    C'0x0F,0x2E,0x24'
#define C_BULL_BD    C'0x1F,0x5C,0x47'
#define C_BEAR       C'0xFF,0x5C,0x5C'
#define C_BEAR_BG    C'0x3A,0x15,0x17'
#define C_BEAR_BD    C'0x6B,0x2A,0x2C'
#define C_WARN       C'0xF2,0xB3,0x3D'
#define C_WARN_BG    C'0x3A,0x2C,0x0E'

#define FONT_TXT   "Segoe UI"
#define FONT_BOLD  "Segoe UI Semibold"
#define FONT_NUM   "Consolas"
#define FONT_SYM   "Segoe UI Symbol"

#define PFX   "FAA_"
int      g_PW = 580;
#define PW    g_PW
#define XL    12
#define XR    (g_PW - 12)

//==================================================================
//  DONNÉES
//==================================================================
string CCY[8] = {"EUR","GBP","AUD","NZD","USD","CAD","CHF","JPY"};
string TFN[4] = {"H4","H1","M15","M5"};
ENUM_TIMEFRAMES TFS[4] = {PERIOD_H4, PERIOD_H1, PERIOD_M15, PERIOD_M5};

struct PairInfo
  {
   string name;
   string sym;
   int    b;
   int    q;
   bool   exists;
  };
PairInfo g_p[28];
int      g_pi[8][8];
string   g_prefix = "", g_suffix = "";
int      g_cp = -1;
// v1.97 : analyser une paire tapée, avec un sens fixé (ne suit plus le duel)
int      g_lock = 0;                  // 0 = sens donné par le duel · +1 achat fixé · -1 vente fixée
int      g_sideSel = 0;               // choix du bouton avant « Analyser »
string   g_edPair = "", g_edMsg = "";
string   SideGV() { return "FAA_side_" + IntegerToString((long)ChartID()); }

// duel
double   g_pct[28];
int      g_wins[8];
double   g_avg[8];
int      g_order[8];
int      g_rankOf[8];
bool     g_duelReady = false;
int      g_strong = -1, g_weak = -1, g_dir = 1;
int      g_anS = -1, g_anW = -1;     // camp utilisé pour la dernière analyse complète
string   g_gridTag = "";

// historique des rangs (bougies M5 clôturées)
#define RK_MAX 40
int      g_rkH[RK_MAX][8];
double   g_avH[RK_MAX][8];
int      g_rkN = 0;
int      g_campAge = 0;               // minutes

// bougies M5 de chaque paire (clôturées + bougie en cours), niveaux du jour, ATR M15
class PairBars
  {
public:
   MqlRates r[];
  };
PairBars g_pb[28];
int      g_m5n[28];
double   g_lvP[28], g_lvR1[28], g_lvS1[28], g_lvR2[28], g_lvS2[28], g_lvOuv[28];
double   g_adr[28], g_atr15[28];
bool     g_lvOk[28];

// analyse multi-UT de la paire du graphique
class TfData
  {
public:
   MqlRates r[];
   int      n;
   double   ema[], macd[], sig[], hist[], atr[];
   bool     ok;
  };
TfData   g_tf[4];

// les règles
#define G_TREND 0
#define G_MOM   1
#define G_FORCE 2
#define G_CORR  3
#define G_LEVEL 4
string   GRN[5] = {"Tendance","Momentum","Force des devises","Corrélation","Niveaux et place"};
string   GRS[5] = {"MM50 · Dow","MACD · bougies · divergences","duel · camp · élan","paires sœurs traduites","Ouv · P · R1/S1 · ADR · rejet"};

struct Rule
  {
   string code;
   string txt;
   int    grp;
   int    v[5];       // H4 H1 M15 M5 Jour : 1 vrai, 0 faux, -1 sans objet / non posée
  };
Rule     g_q[32];
int      g_qN = 0;
int      g_gT[5][5], g_gA[5][5];      // vrais / posées par groupe et par colonne (4 UT + Jour)
int      g_phase[4];                  // phase du momentum par UT
string   PHN[4] = {"Démarrage","Expansion","Contraction","Inversion"};
double   g_gPct[5];
bool     g_gHas[5];
double   g_conv = 50;

// paires sœurs
struct Sister
  {
   int    p;          // paire
   int    cur;        // devise traitée (forte ou faible)
   int    other;      // autre devise
   int    sg;         // +1 si une hausse de la paire va dans notre sens
   double ch15, ch5;  // variation traduite (+ = notre sens), %
   int    ev;         // 0 rien, -1 rejet / cassure CONTRE nous à un niveau, +1 cassure DANS notre sens
   string evLvl;      // nom du niveau
   double evPx;       // prix du niveau
  };
Sister   g_sis[12];
int      g_sisN = 0;

// verdict
string   g_vTitle = "CHARGEMENT", g_vLine = "", g_profile = "", g_chg1 = "", g_chg2 = "", g_lvLine = "", g_fibLine = "";
color    g_vCol = C_T3, g_vBg = C_HEAD, g_vBd = C_LINE;
bool     g_veto = false;
int      g_vCode = 4;                 // 0 continuation, 1 repli, 2 attendre, 3 retournement, 4 pas d'opportunité, 5 veto
string   g_myLvl = "";
string   g_sigTxt = "";               // signal de corrélation (remplace le veto : il informe, il ne bloque pas)
int      g_sigN = 0;
double   g_room = 0, g_risk = 0;      // place jusqu'au prochain niveau / risque jusqu'au stop de structure (pips)
double   g_dpiK = 1.0;

// v1.10 : contexte, source du mouvement, mémoire, conclusion
string   CTXN[7] = {"Tendance","Correction","Range","Transition","Expansion","Épuisement","Indéterminé"};
int      g_ctx = 6;
string   g_ctxWhy = "";
double   g_adrUsed = 0, g_ext = 0, g_fib38 = 0, g_fib50 = 0, g_fib618 = 0;
bool     g_hasFib = false;
double   g_guard[4];
double   g_srcS = 0, g_srcW = 0;
int      g_srcSn = 0, g_srcWn = 0;
string   g_srcLine = "";
string   g_domT = "", g_altT = "", g_invT = "", g_oppT = "";
double   g_domP = -1, g_altP = -1;
struct Snap
  {
   bool   ok;
   string verdict;
   int    ctx;
   double pct[5];
   int    phase[4];
   int    sOk, wOk;
   bool   veto;
  };
Snap     g_prev;
string   g_chgTxt[3];
int      g_chgDir[3];
int      g_chgN = 0;
string   g_msg = "";

// état
datetime g_barKey = 0;
bool     g_detail = false;
bool     g_full   = false;
int      g_page   = 0;                // v2.01 : vue « Tout » en 3 pages
int      g_px = 0, g_py = 0;          // position du panneau (déplaçable)
bool     g_drag = false, g_prevLeft = false;
int      g_dX = 0, g_dY = 0;
// alertes
string   g_shownV = "", g_pendV = "";
bool     g_shownVeto = false;
datetime g_pendSince = 0;
datetime g_toastT = 0;
#define TPFX "FAAT_"
bool     g_collapsed = false;
double   g_k = 1.0;
int      g_scaleAdj = 0;              // v1.99 : boutons A− / A+, mémorisés par graphique
bool     g_needHeavy = true;          // v1.99 : calculs lourds (groupe, devises) une fois par bougie M5

//==================================================================
//  OUTILS
//==================================================================
string Num(double v, int digits)
  {
   string s = DoubleToString(v, digits);
   StringReplace(s, ".", ",");
   return s;
  }
string SNum(double v, int digits) { return (v > 0 ? "+" : "") + Num(v, digits); }

double PipOf(const string sym)
  {
   int dg = (int)SymbolInfoInteger(sym, SYMBOL_DIGITS);
   double pt = SymbolInfoDouble(sym, SYMBOL_POINT);
   return (dg == 3 || dg == 5) ? pt * 10.0 : pt;
  }

datetime NthSunday(const int year, const int month, const int nth)
  {
   MqlDateTime m;
   m.year = year; m.mon = month; m.day = 1; m.hour = 0; m.min = 0; m.sec = 0;
   datetime t = StructToTime(m);
   TimeToStruct(t, m);
   int day = (m.day_of_week == 0) ? 1 : 8 - m.day_of_week;
   m.day = day + 7 * (nth - 1);
   return StructToTime(m);
  }

int ServerOffset()
  {
   if(InpSrvOffset == SRV_MANUAL)
      return InpSrvGmtHours * 3600;
   if(InpSrvOffset == SRV_EET_US)
     {
      datetime t = TimeTradeServer();
      MqlDateTime d;
      TimeToStruct(t, d);
      bool dst = (t >= NthSunday(d.year, 3, 2) && t < NthSunday(d.year, 11, 1));
      return (dst ? 3 : 2) * 3600;
     }
   double dd = (double)(TimeTradeServer() - TimeGMT());
   return (int)(MathRound(dd / 1800.0) * 1800.0);
  }
datetime ServerToBenin(datetime t) { return t - ServerOffset() + 3600; }

int Dow(datetime t)
  {
   MqlDateTime d;
   TimeToStruct(t, d);
   return d.day_of_week;
  }

void BuildPairs()
  {
   g_prefix = InpSymbolPrefix;
   g_suffix = InpSymbolSuffix;
   if(InpSymbolPrefix == "" && InpSymbolSuffix == "")
     {
      string up = _Symbol;
      StringToUpper(up);
      for(int a = 0; a < 8 && g_prefix == "" && g_suffix == ""; a++)
         for(int c = 0; c < 8; c++)
           {
            if(a == c)
               continue;
            int pos = StringFind(up, CCY[a] + CCY[c]);
            if(pos >= 0)
              {
               g_prefix = StringSubstr(_Symbol, 0, pos);
               g_suffix = StringSubstr(_Symbol, pos + 6);
               break;
              }
           }
     }
   int n = 0;
   for(int i = 0; i < 8; i++)
      for(int j = i + 1; j < 8; j++)
        {
         g_p[n].name   = CCY[i] + CCY[j];
         g_p[n].sym    = g_prefix + g_p[n].name + g_suffix;
         g_p[n].b      = i;
         g_p[n].q      = j;
         g_p[n].exists = SymbolSelect(g_p[n].sym, true);
         g_pi[i][j] = n;
         g_pi[j][i] = n;
         n++;
        }
   for(int i = 0; i < 8; i++)
      g_pi[i][i] = 0;
   g_cp = -1;
   string up2 = _Symbol;
   StringToUpper(up2);
   for(int i = 0; i < 28; i++)
      if(g_p[i].sym == _Symbol)
         g_cp = i;
   if(g_cp < 0)
      for(int i = 0; i < 28; i++)
         if(StringFind(up2, g_p[i].name) >= 0)
           {
            g_cp = i;
            break;
           }
  }

// x/7 et classement (même moteur que Pivots, Gate et Historique)
void RankFrom(const double &pct[], int &w[], double &av[], int &ord[])
  {
   for(int a = 0; a < 8; a++)
     {
      int ww = 0;
      double sum = 0;
      for(int b = 0; b < 8; b++)
        {
         if(a == b)
            continue;
         int i = g_pi[a][b];
         double v = (g_p[i].b == a) ? pct[i] : -pct[i];
         if(v > 0)
            ww++;
         sum += v;
        }
      w[a] = ww;
      av[a] = sum / 7.0;
      ord[a] = a;
     }
   for(int i = 0; i < 7; i++)
      for(int j = 0; j < 7 - i; j++)
        {
         int x = ord[j], y = ord[j + 1];
         if(w[y] > w[x] || (w[y] == w[x] && av[y] > av[x]))
           {
            ord[j] = y;
            ord[j + 1] = x;
           }
        }
   int i01 = g_pi[ord[0]][ord[1]];
   double v01 = (g_p[i01].b == ord[0]) ? pct[i01] : -pct[i01];
   if(v01 < 0)
     {
      int t1 = ord[0];
      ord[0] = ord[1];
      ord[1] = t1;
     }
   int i76 = g_pi[ord[7]][ord[6]];
   double v76 = (g_p[i76].b == ord[7]) ? pct[i76] : -pct[i76];
   if(v76 > 0)
     {
      int t2 = ord[7];
      ord[7] = ord[6];
      ord[6] = t2;
     }
  }

// clôture de la paire p à la bougie M5 qui commence à t (ou la précédente)
double CloseAt(const int p, const datetime t)
  {
   int n = g_m5n[p];
   for(int i = n - 1; i >= 0; i--)
      if(g_pb[p].r[i].time <= t)
         return g_pb[p].r[i].close;
   return 0;
  }

double DayOpenAt(const int p, const datetime t)
  {
   int sh = iBarShift(g_p[p].sym, PERIOD_D1, t, false);
   if(sh < 0)
      return 0;
   return iOpen(g_p[p].sym, PERIOD_D1, sh);
  }

//==================================================================
//  CHARGEMENT (à chaque nouvelle bougie M5)
//==================================================================
bool LoadPairs()
  {
   int ok = 0;
   for(int p = 0; p < 28; p++)
     {
      if(!g_p[p].exists)
         continue;
      string s = g_p[p].sym;
      MqlRates tmp[];
      int n = CopyRates(s, PERIOD_M5, 0, 300, tmp);   // v1.94 : toute la journée (règle du groupe)
      if(n < 40)
        {
         if(g_lvOk[p] && g_m5n[p] >= 40)
            ok++;                           // v1.99 : MT5 n'a pas répondu, on garde les données précédentes
         continue;
        }
      ArrayCopy(g_pb[p].r, tmp, 0, 0, WHOLE_ARRAY);
      ArrayResize(g_pb[p].r, n);
      g_m5n[p] = n;
      // niveaux : pivots classiques de la veille ouvrable, ouverture du jour, ADR
      MqlRates d[];
      int nd = CopyRates(s, PERIOD_D1, 0, InpAdrDays + 8, d);
      if(nd < 5)
        {
         if(g_lvOk[p])
            ok++;
         continue;
        }
      int y = -1;
      for(int i = nd - 2; i >= 0; i--)
         if(Dow(d[i].time) != 0 && Dow(d[i].time) != 6)
           {
            y = i;
            break;
           }
      if(y < 0)
         continue;
      double H = d[y].high, B = d[y].low, Cl = d[y].close, Pv = (H + B + Cl) / 3.0;
      g_lvP[p]  = Pv;
      g_lvR1[p] = 2 * Pv - B;
      g_lvS1[p] = 2 * Pv - H;
      g_lvR2[p] = Pv + (H - B);
      g_lvS2[p] = Pv - (H - B);
      g_lvOuv[p] = d[nd - 1].open;
      double sum = 0;
      int cnt = 0;
      for(int i = nd - 2; i >= 0 && cnt < InpAdrDays; i--)
         if(Dow(d[i].time) != 0 && Dow(d[i].time) != 6)
           {
            sum += d[i].high - d[i].low;
            cnt++;
           }
      g_adr[p] = (cnt > 0) ? sum / cnt : 0;
      // ATR M15 (14)
      MqlRates m[];
      int nm = CopyRates(s, PERIOD_M15, 1, 30, m);
      if(nm < 16)
        {
         if(g_lvOk[p])
            ok++;
         continue;
        }
      double a = 0;
      for(int i = 1; i < nm; i++)
        {
         double tr = MathMax(m[i].high - m[i].low, MathMax(MathAbs(m[i].high - m[i - 1].close), MathAbs(m[i].low - m[i - 1].close)));
         a = (i == 1) ? tr : (a * 13.0 + tr) / 14.0;
        }
      g_atr15[p] = a;
      g_lvOk[p] = (a > 0);
      if(g_lvOk[p])
         ok++;
     }
   return ok == 28;
  }

// duel actuel (prix en direct) + historique des rangs sur les bougies M5 clôturées
void ComputeDuel()
  {
   g_duelReady = false;
   int ok = 0;
   for(int p = 0; p < 28; p++)
     {
      g_pct[p] = 0;
      MqlTick t;
      if(!SymbolInfoTick(g_p[p].sym, t) || t.bid <= 0)
         continue;
      double ref = DayOpenAt(p, TimeTradeServer());
      if(ref <= 0)
         continue;
      g_pct[p] = (t.bid / ref - 1.0) * 100.0;
      ok++;
     }
   if(ok < 28)
      return;
   RankFrom(g_pct, g_wins, g_avg, g_order);
   for(int r = 0; r < 8; r++)
      g_rankOf[g_order[r]] = r;
   g_duelReady = true;
   // paire du graphique : sens donné par le duel
   int b = g_p[g_cp].b, q = g_p[g_cp].q;
   g_dir = (g_rankOf[b] < g_rankOf[q]) ? 1 : -1;
   if(g_lock != 0)
      g_dir = g_lock;                     // sens fixé par toi : on garde la même lecture même si le duel change
   g_strong = (g_dir > 0) ? b : q;
   g_weak   = (g_dir > 0) ? q : b;
   int sR = g_rankOf[g_strong], wR = g_rankOf[g_weak];
   if(sR == 0 && wR == 7)
      g_gridTag = "1×1";
   else if(sR == 0 && wR == 6)
      g_gridTag = "1×2";
   else if(sR == 1 && wR == 7)
      g_gridTag = "2×1";
   else if(sR == 1 && wR == 6)
      g_gridTag = "2×2";
   else
      g_gridTag = IntegerToString(sR + 1) + "×" + IntegerToString(8 - wR) + " hors grille";
  }

void ComputeRankHistory()
  {
   g_rkN = 0;
   datetime cur = g_pb[g_cp].r[g_m5n[g_cp] - 1].time;           // bougie en cours
   double pct[28];
   int w[8], ord[8];
   double av[8];
   for(int k = 1; k <= RK_MAX; k++)
     {
      // bougie qui commence à t et clôture à t + 5 min = cur - 5 min × (k - 1) :
      // g_rkH[k - 1] est le classement à cet instant de clôture (0 = maintenant, 3 = il y a 15 min)
      datetime t = cur - 300 * k;
      bool ok = true;
      for(int p = 0; p < 28 && ok; p++)
        {
         double cc = CloseAt(p, t), o = DayOpenAt(p, t);
         if(cc <= 0 || o <= 0)
            ok = false;
         else
            pct[p] = (cc / o - 1.0) * 100.0;
        }
      if(!ok)
         break;
      RankFrom(pct, w, av, ord);
      for(int r = 0; r < 8; r++)
         g_rkH[k - 1][ord[r]] = r;
      for(int c = 0; c < 8; c++)
         g_avH[k - 1][c] = av[c];
      g_rkN = k;
     }
   // âge du camp : forte dans les 2 premières et faible dans les 2 dernières, sans interruption
   int age = 0;
   for(int k = 0; k < g_rkN; k++)
     {
      if(g_rkH[k][g_strong] <= 1 && g_rkH[k][g_weak] >= 6)
         age++;
      else
         break;
     }
   g_campAge = age * 5;
  }

//==================================================================
//  INDICATEURS SUR LES 4 UT
//==================================================================
void EmaArr(const double &src[], const int n, const int per, double &out[])
  {
   ArrayResize(out, n);
   double a = 2.0 / (per + 1.0);
   for(int i = 0; i < n; i++)
      out[i] = (i == 0) ? src[0] : a * src[i] + (1 - a) * out[i - 1];
  }

bool LoadTf(const int k)
  {
   g_tf[k].ok = false;
   int n = CopyRates(_Symbol, TFS[k], 0, 400, g_tf[k].r);
   if(n < InpMaPer + 20)
      return false;
   g_tf[k].n = n;
   double cl[];
   ArrayResize(cl, n);
   for(int i = 0; i < n; i++)
      cl[i] = g_tf[k].r[i].close;
   EmaArr(cl, n, InpMaPer, g_tf[k].ema);
   double ef[], es[];
   EmaArr(cl, n, InpMacdFast, ef);
   EmaArr(cl, n, InpMacdSlow, es);
   ArrayResize(g_tf[k].macd, n);
   for(int i = 0; i < n; i++)
      g_tf[k].macd[i] = ef[i] - es[i];
   EmaArr(g_tf[k].macd, n, InpMacdSig, g_tf[k].sig);
   ArrayResize(g_tf[k].hist, n);
   for(int i = 0; i < n; i++)
      g_tf[k].hist[i] = g_tf[k].macd[i] - g_tf[k].sig[i];
   ArrayResize(g_tf[k].atr, n);
   for(int i = 0; i < n; i++)
     {
      double tr = g_tf[k].r[i].high - g_tf[k].r[i].low;
      if(i > 0)
         tr = MathMax(tr, MathMax(MathAbs(g_tf[k].r[i].high - g_tf[k].r[i - 1].close), MathAbs(g_tf[k].r[i].low - g_tf[k].r[i - 1].close)));
      g_tf[k].atr[i] = (i == 0) ? tr : (g_tf[k].atr[i - 1] * 13.0 + tr) / 14.0;
     }
   g_tf[k].ok = true;
   return true;
  }

// sommets (+1) et creux (-1) confirmés, filtrés : alternés et assez écartés (théorie de Dow)
int g_swI[], g_swT[];
double g_swV[];
int Swings(const int k)
  {
   int n = g_tf[k].n, m = InpSwingBars, cnt = 0;
   ArrayResize(g_swI, 0);
   ArrayResize(g_swT, 0);
   ArrayResize(g_swV, 0);
   int last = n - 2 - m;                     // la fractale doit être confirmée par des bougies clôturées
   for(int i = MathMax(m, n - 250); i <= last; i++)
     {
      bool hi = true, lo = true;
      for(int j = 1; j <= m; j++)
        {
         if(g_tf[k].r[i].high <= g_tf[k].r[i - j].high || g_tf[k].r[i].high < g_tf[k].r[i + j].high)
            hi = false;
         if(g_tf[k].r[i].low >= g_tf[k].r[i - j].low || g_tf[k].r[i].low > g_tf[k].r[i + j].low)
            lo = false;
        }
      for(int s = 0; s < 2; s++)
        {
         int type = (s == 0) ? 1 : -1;
         if((type == 1 && !hi) || (type == -1 && !lo))
            continue;
         double v = (type == 1) ? g_tf[k].r[i].high : g_tf[k].r[i].low;
         if(cnt > 0 && g_swT[cnt - 1] == type)
           {
            // deux sommets (ou creux) de suite : on garde le plus extrême
            if((type == 1 && v > g_swV[cnt - 1]) || (type == -1 && v < g_swV[cnt - 1]))
              {
               g_swV[cnt - 1] = v;
               g_swI[cnt - 1] = i;
              }
            continue;
           }
         if(cnt > 0 && MathAbs(v - g_swV[cnt - 1]) < InpSwingMinAtr * g_tf[k].atr[i])
            continue;                          // jambe trop petite : du bruit
         ArrayResize(g_swI, cnt + 1);
         ArrayResize(g_swT, cnt + 1);
         ArrayResize(g_swV, cnt + 1);
         g_swI[cnt] = i;
         g_swT[cnt] = type;
         g_swV[cnt] = v;
         cnt++;
        }
     }
   return cnt;
  }

// les deux derniers points d'un type : indices dans g_sw (a = le plus récent, b = le précédent)
bool LastTwo(const int cnt, const int type, int &a, int &b)
  {
   a = -1;
   b = -1;
   for(int i = cnt - 1; i >= 0; i--)
      if(g_swT[i] == type)
        {
         if(a < 0)
            a = i;
         else
           {
            b = i;
            return true;
           }
        }
   return false;
  }

//==================================================================
//  LES RÈGLES
//==================================================================
int AddRule(const string code, const string txt, const int grp)
  {
   int i = g_qN++;
   g_q[i].code = code;
   g_q[i].txt = txt;
   g_q[i].grp = grp;
   for(int k = 0; k < 5; k++)
      g_q[i].v[k] = -1;
   return i;
  }
void SetV(const int i, const int k, const bool val) { g_q[i].v[k] = val ? 1 : 0; }

string LvName(const int p, const double v)
  {
   if(v == g_lvR1[p]) return "R1";
   if(v == g_lvS1[p]) return "S1";
   if(v == g_lvR2[p]) return "R2";
   if(v == g_lvS2[p]) return "S2";
   if(v == g_lvP[p])  return "P";
   return "Ouv";
  }

// une paire sœur a-t-elle touché un niveau puis réagi d'au moins InpVetoAtr dans le sens s (+1 haut, -1 bas) ?
bool LevelReaction(const int p, const int s, double &lvl)
  {
   double L[6];
   L[0] = g_lvR1[p]; L[1] = g_lvS1[p]; L[2] = g_lvR2[p]; L[3] = g_lvS2[p]; L[4] = g_lvP[p]; L[5] = g_lvOuv[p];
   int n = g_m5n[p];
   if(n < InpVetoBars + 2)
      return false;
   double last = g_pb[p].r[n - 2].close;          // dernière bougie clôturée
   for(int j = 0; j < 6; j++)
     {
      bool touched = false;
      for(int i = n - 1 - InpVetoBars; i <= n - 2; i++)
         if(g_pb[p].r[i].low <= L[j] && g_pb[p].r[i].high >= L[j])
            touched = true;
      if(!touched)
         continue;
      if(s * (last - L[j]) >= InpVetoAtr * g_atr15[p])
        {
         lvl = L[j];
         return true;
        }
     }
   return false;
  }

void BuildSisters()
  {
   g_sisN = 0;
   for(int side = 0; side < 2; side++)
     {
      int cur = (side == 0) ? g_weak : g_strong;
      int want = (side == 0) ? -1 : 1;           // la faible doit baisser, la forte monter
      for(int o = 0; o < 8; o++)
        {
         if(o == g_strong || o == g_weak)
            continue;
         int p = g_pi[cur][o];
         Sister s;
         s.p = p;
         s.cur = cur;
         s.other = o;
         // une hausse de la paire = hausse de sa devise de base
         int curUp = (g_p[p].b == cur) ? 1 : -1;
         s.sg = curUp * want;
         int n = g_m5n[p];
         double c1 = g_pb[p].r[n - 2].close, c2 = g_pb[p].r[n - 3].close, c4 = g_pb[p].r[n - 5].close;
         s.ch15 = (c1 / c4 - 1.0) * 100.0 * s.sg;
         s.ch5  = (c1 / c2 - 1.0) * 100.0 * s.sg;
         s.ev = 0;
         s.evLvl = "";
         s.evPx = 0;
         double lv = 0;
         if(LevelReaction(p, -s.sg, lv))
           {
            s.ev = -1;
            s.evLvl = LvName(p, lv);
            s.evPx = lv;
           }
         else if(LevelReaction(p, s.sg, lv))
           {
            s.ev = 1;
            s.evLvl = LvName(p, lv);
            s.evPx = lv;
           }
         g_sis[g_sisN++] = s;
        }
     }
  }

// distance au prochain niveau dans le sens du trade (0 si aucun)
double NextLevel(const double px, double &lvl)
  {
   double L[6];
   L[0] = g_lvR1[g_cp]; L[1] = g_lvS1[g_cp]; L[2] = g_lvR2[g_cp]; L[3] = g_lvS2[g_cp]; L[4] = g_lvP[g_cp]; L[5] = g_lvOuv[g_cp];
   double best = 0;
   lvl = 0;
   for(int j = 0; j < 6; j++)
     {
      double dd = g_dir * (L[j] - px);
      if(dd >= 0 && (lvl == 0 || dd < best))
        {
         best = dd;
         lvl = L[j];
        }
     }
   return best;
  }

void BuildRules()
  {
   g_qN = 0;
   int d = g_dir;
   //---------------- TENDANCE ----------------
   int t1 = AddRule("T1", "Prix du bon côté de la MM50", G_TREND);
   int t2 = AddRule("T2", "La MM50 penche dans le bon sens", G_TREND);
   int t3 = AddRule("T3", "Dow : sommets et creux dans le bon sens", G_TREND);
   int t4 = AddRule("T4", "Dow : structure pas cassée", G_TREND);
   //---------------- MOMENTUM ----------------
   int m1 = AddRule("M1", "Ligne MACD du bon côté de zéro", G_MOM);
   int m2 = AddRule("M2", "Histogramme qui pousse dans le bon sens", G_MOM);
   int m3 = AddRule("M3", "Bougies fortes dans le bon sens (2 sur 3)", G_MOM);
   int m4 = AddRule("M4", "Pas de divergence classique contre nous", G_MOM);
   int m5 = AddRule("M5", "Divergence cachée dans notre sens", G_MOM);
   //---------------- NIVEAUX (rejet par UT) ----------------
   int n5 = AddRule("N5", "Pas de mèche de rejet sur un niveau", G_LEVEL);

   double Lv[6];
   Lv[0] = g_lvR1[g_cp]; Lv[1] = g_lvS1[g_cp]; Lv[2] = g_lvR2[g_cp]; Lv[3] = g_lvS2[g_cp]; Lv[4] = g_lvP[g_cp]; Lv[5] = g_lvOuv[g_cp];

   for(int k = 0; k < 4; k++)
     {
      g_phase[k] = 2;
      g_guard[k] = 0;
     }
   for(int k = 0; k < 4; k++)
     {
      if(!g_tf[k].ok)
         continue;
      int n = g_tf[k].n, c = n - 2;             // dernière bougie clôturée
      double cl = g_tf[k].r[c].close;
      SetV(t1, k, d * (cl - g_tf[k].ema[c]) > 0);
      SetV(t2, k, d * (g_tf[k].ema[c] - g_tf[k].ema[c - InpMaSlopeBars]) > 0);
      int cnt = Swings(k);
      int hA, hB, lA, lB;
      bool hOk = LastTwo(cnt, 1, hA, hB), lOk = LastTwo(cnt, -1, lA, lB);
      if(hOk && lOk)
        {
         bool up = g_swV[hA] > g_swV[hB] && g_swV[lA] > g_swV[lB];
         bool dn = g_swV[hA] < g_swV[hB] && g_swV[lA] < g_swV[lB];
         SetV(t3, k, d > 0 ? up : dn);
         // structure : pas de clôture au-delà du dernier creux (achat) ou sommet (vente) confirmé
         double guard = (d > 0) ? g_swV[lA] : g_swV[hA];
         g_guard[k] = guard;
         SetV(t4, k, d * (cl - guard) > 0);
         // divergence classique : nouveau sommet (achat) mais MACD plus bas
         if(d > 0)
            SetV(m4, k, !(g_swV[hA] > g_swV[hB] && g_tf[k].macd[g_swI[hA]] < g_tf[k].macd[g_swI[hB]]));
         else
            SetV(m4, k, !(g_swV[lA] < g_swV[lB] && g_tf[k].macd[g_swI[lA]] > g_tf[k].macd[g_swI[lB]]));
         // divergence cachée : creux plus haut (achat) mais MACD plus bas → vrai, sinon sans objet
         if(d > 0 && g_swV[lA] > g_swV[lB] && g_tf[k].macd[g_swI[lA]] < g_tf[k].macd[g_swI[lB]])
            SetV(m5, k, true);
         if(d < 0 && g_swV[hA] < g_swV[hB] && g_tf[k].macd[g_swI[hA]] > g_tf[k].macd[g_swI[hB]])
            SetV(m5, k, true);
        }
      SetV(m1, k, d * g_tf[k].macd[c] > 0);
      // phase du momentum : démarrage, expansion, contraction, inversion
      double hc = d * g_tf[k].hist[c], hp = d * g_tf[k].hist[c - 1], mc = d * g_tf[k].macd[c];
      bool crossed = false;
      for(int j = c - 3; j <= c - 1; j++)
         if(d * g_tf[k].macd[j] <= 0)
            crossed = true;
      if(mc <= 0)
         g_phase[k] = 3;
      else if(hc > 0 && hc >= hp)
         g_phase[k] = crossed ? 0 : 1;
      else
         g_phase[k] = 2;
      SetV(m2, k, d * g_tf[k].hist[c] > 0 && d * g_tf[k].hist[c] >= d * g_tf[k].hist[c - 1]);
      int strong = 0;
      for(int i = c - 2; i <= c; i++)
        {
         double body = g_tf[k].r[i].close - g_tf[k].r[i].open, rg = g_tf[k].r[i].high - g_tf[k].r[i].low;
         if(rg > 0 && d * body > 0 && MathAbs(body) >= InpBodyPct / 100.0 * rg)
            strong++;
        }
      SetV(m3, k, strong >= 2);
      // N5 : rejet sur un niveau (H1, M15, M5)
      if(k >= 1)
        {
         bool rej = false;
         double hi = g_tf[k].r[c].high, lo = g_tf[k].r[c].low, op = g_tf[k].r[c].open, rg = hi - lo;
         for(int j = 0; j < 6 && rg > 0; j++)
           {
            if(lo > Lv[j] || hi < Lv[j])
               continue;
            double wick = (d > 0) ? hi - MathMax(op, cl) : MathMin(op, cl) - lo;   // mèche contre nous
            if(wick >= InpWickPct / 100.0 * rg)
               rej = true;
           }
         SetV(n5, k, !rej);
        }
     }

   //---------------- FORCE DES DEVISES (une fois, colonne Jour) ----------------
   int f1 = AddRule("F1", "La forte est 1re ou 2e du duel", G_FORCE);
   int f2 = AddRule("F2", "La faible est 1re ou 2e vendeuse", G_FORCE);
   int f3 = AddRule("F3", "Duel tenu (forte ≥ 6/7, faible ≤ 1/7)", G_FORCE);
   int f4 = AddRule("F4", "Camp stable depuis " + IntegerToString(InpCampMin) + " min", G_FORCE);
   int f5 = AddRule("F5", "Élan 15 min : la forte monte, la faible baisse", G_FORCE);
   SetV(f1, 4, g_rankOf[g_strong] <= 1);
   SetV(f2, 4, g_rankOf[g_weak] >= 6);
   SetV(f3, 4, g_wins[g_strong] >= 6 && g_wins[g_weak] <= 1);
   SetV(f4, 4, g_campAge >= InpCampMin);
   // g_avH[3] = classement à la clôture d'il y a 15 min (voir ComputeRankHistory)
   if(g_rkN >= 4)
      SetV(f5, 4, g_avg[g_strong] > g_avH[3][g_strong] && g_avg[g_weak] < g_avH[3][g_weak]);

   //---------------- CORRÉLATION (colonnes M15 et M5) ----------------
   int c1 = AddRule("C1", "La faible est faible partout (" + IntegerToString(InpSisterMin) + "/6)", G_CORR);
   int c2 = AddRule("C2", "La forte est forte partout (" + IntegerToString(InpSisterMin) + "/6)", G_CORR);
   int c3 = AddRule("C3", "Aucune sœur ne rejette un niveau contre nous", G_CORR);
   int c4 = AddRule("C4", "Une sœur casse un niveau dans notre sens", G_CORR);
   int c5 = AddRule("C5", "Le recul de la paire est isolé", G_CORR);
   int nC = g_m5n[g_cp];
   double pc1 = g_pb[g_cp].r[nC - 2].close, pc2 = g_pb[g_cp].r[nC - 3].close, pc4 = g_pb[g_cp].r[nC - 5].close;
   for(int col = 2; col <= 3; col++)
     {
      int wOk = 0, sOk = 0, hold = 0;
      bool against = false, favour = false;
      for(int i = 0; i < g_sisN; i++)
        {
         double ch = (col == 2) ? g_sis[i].ch15 : g_sis[i].ch5;
         if(ch > 0)
           {
            if(i < 6)
               wOk++;
            else
               sOk++;
           }
         if(ch >= -0.005)
            hold++;
         if(g_sis[i].ev < 0)
            against = true;
         if(g_sis[i].ev > 0)
            favour = true;
        }
      SetV(c1, col, wOk >= InpSisterMin);
      SetV(c2, col, sOk >= InpSisterMin);
      SetV(c3, col, !against);
      SetV(c4, col, favour);
      double mv = (col == 2) ? pc1 / pc4 - 1.0 : pc1 / pc2 - 1.0;
      if(g_dir * mv < 0)
         SetV(c5, col, hold >= 8);
     }

   //---------------- NIVEAUX DU JOUR (colonne Jour) ----------------
   int nn1 = AddRule("N1", "Du bon côté de l'ouverture du jour", G_LEVEL);
   int nn2 = AddRule("N2", "Du bon côté du pivot P", G_LEVEL);
   int nn3 = AddRule("N3", "Prochain niveau assez loin", G_LEVEL);
   int nn4 = AddRule("N4", "Journée pas épuisée (ADR ou momentum H1/M15 encore en expansion)", G_LEVEL);
   int nn6 = AddRule("N6", "Le repli est sain (≤ 61,8 %)", G_LEVEL);
   int nn7 = AddRule("N7", "Place jusqu'au prochain niveau ≥ risque (stop de structure M15)", G_LEVEL);
   int nn8 = AddRule("N8", "Moins de 70 % de l'ADR fait depuis l'ouverture", G_LEVEL);
   MqlTick tk;
   SymbolInfoTick(_Symbol, tk);
   double px = tk.bid, a15 = g_atr15[g_cp];
   SetV(nn1, 4, g_dir * (px - g_lvOuv[g_cp]) > 0);
   SetV(nn2, 4, g_dir * (px - g_lvP[g_cp]) > 0);
   double nxt = 0;
   double dist = NextLevel(px, nxt);
   SetV(nn3, 4, nxt == 0 || dist >= InpNextAtr * a15);
   double dHi = iHigh(_Symbol, PERIOD_D1, 0), dLo = iLow(_Symbol, PERIOD_D1, 0);
   double used = (g_adr[g_cp] > 0) ? (dHi - dLo) / g_adr[g_cp] * 100.0 : 0;
   // un ADR élevé n'est un épuisement que si le momentum se contracte
   SetV(nn4, 4, used < InpAdrMax || (g_phase[1] <= 1 && g_phase[2] <= 1));
   double ext = (g_dir > 0) ? dHi : dLo, imp = g_dir * (ext - g_lvOuv[g_cp]);
   g_adrUsed = used;
   g_ext = ext;
   g_hasFib = false;
   g_fibLine = "";
   if(imp >= InpImpulseAtr * a15)
     {
      double retr = g_dir * (ext - px) / imp;
      if(retr >= 0.3)
         SetV(nn6, 4, retr <= 0.618);
      int dg = _Digits;
      g_hasFib = true;
      g_fib38 = ext - g_dir * 0.382 * imp;
      g_fib50 = ext - g_dir * 0.5 * imp;
      g_fib618 = ext - g_dir * 0.618 * imp;
      g_fibLine = "Impulsion " + Num(g_lvOuv[g_cp], dg) + " → " + Num(ext, dg) + " · repli " + Num(retr * 100.0, 0) + " %"
                  + "  ·  38 % " + Num(ext - g_dir * 0.382 * imp, dg) + "  50 % " + Num(ext - g_dir * 0.5 * imp, dg)
                  + "  61,8 % " + Num(ext - g_dir * 0.618 * imp, dg);
     }
   g_lvLine = "Ouv " + Num(g_lvOuv[g_cp], _Digits) + "  ·  P " + Num(g_lvP[g_cp], _Digits)
              + "  ·  " + (nxt != 0 ? "prochain niveau " + LvName(g_cp, nxt) + " à " + Num(dist / PipOf(_Symbol), 1) + " p" : "aucun niveau devant")
              + "  ·  ADR " + Num(used, 0) + " %";
   // place restante : distance au prochain niveau (≥ 0,5 ATR) comparée au risque jusqu'au stop de structure M15
   double pp = PipOf(_Symbol);
   double rk = (g_guard[2] > 0 && g_dir * (px - g_guard[2]) > 0) ? g_dir * (px - g_guard[2]) + 2 * pp : 1.5 * a15;
   double rm = 0;
   double L7[6];
   L7[0] = g_lvR1[g_cp]; L7[1] = g_lvS1[g_cp]; L7[2] = g_lvR2[g_cp]; L7[3] = g_lvS2[g_cp]; L7[4] = g_lvP[g_cp]; L7[5] = g_lvOuv[g_cp];
   for(int q = 0; q < 6; q++)
     {
      double dq = g_dir * (L7[q] - px);
      if(dq >= InpNextAtr * a15 && (rm == 0 || dq < rm))
         rm = dq;
     }
   double doneAdr = (g_adr[g_cp] > 0) ? g_dir * (px - g_lvOuv[g_cp]) / g_adr[g_cp] : 0;
   g_risk = rk / pp;
   g_room = rm / pp;
   SetV(nn7, 4, rm > 0 ? rm >= rk : doneAdr < 0.7);
   SetV(nn8, 4, doneAdr < 0.7);
   g_lvLine += "  ·  place " + (rm > 0 ? Num(g_room, 1) + " p" : "libre") + " / risque " + Num(g_risk, 1) + " p";

   // totaux par groupe
   for(int gI = 0; gI < 5; gI++)
      for(int k = 0; k < 5; k++)
        {
         g_gT[gI][k] = 0;
         g_gA[gI][k] = 0;
        }
   for(int i = 0; i < g_qN; i++)
      for(int k = 0; k < 5; k++)
         if(g_q[i].v[k] >= 0)
           {
            g_gA[g_q[i].grp][k]++;
            g_gT[g_q[i].grp][k] += g_q[i].v[k];
           }
   double wsum = 0, acc = 0;
   double W[5];
   W[0] = InpWTrend; W[1] = InpWMom; W[2] = InpWForce; W[3] = InpWCorr; W[4] = InpWLevel;
   for(int gI = 0; gI < 5; gI++)
     {
      int a = 0, t = 0;
      for(int k = 0; k < 5; k++)
        {
         a += g_gA[gI][k];
         t += g_gT[gI][k];
        }
      g_gHas[gI] = (a > 0);
      g_gPct[gI] = (a > 0) ? 100.0 * t / a : 0;
      if(a > 0)
        {
         acc += W[gI] * g_gPct[gI];
         wsum += W[gI];
        }
     }
   g_conv = (wsum > 0) ? acc / wsum : 50;
  }

int RuleV(const string code, const int k)
  {
   for(int i = 0; i < g_qN; i++)
      if(g_q[i].code == code)
         return g_q[i].v[k];
   return -1;
  }

//==================================================================
//  LE VERDICT
//==================================================================
void BuildVerdict()
  {
   string PN = g_p[g_cp].name, SN = CCY[g_strong], Wk = CCY[g_weak];
   MqlTick tk;
   SymbolInfoTick(_Symbol, tk);
   double px = tk.bid, a15 = g_atr15[g_cp];
   double nxt = 0, dist = NextLevel(px, nxt);
   // notre paire est-elle sur un niveau dans le sens du trade ?
   bool onLevel = (nxt != 0 && dist <= InpWallAtr * a15);
   string myLvl = onLevel ? LvName(g_cp, nxt) : "";
   g_myLvl = "";
   if(!onLevel)
     {
      double lv = 0;
      if(LevelReaction(g_cp, -g_dir, lv) || (g_dir > 0 ? iHigh(_Symbol, PERIOD_M15, 0) >= g_lvR1[g_cp] && px < g_lvR1[g_cp]
                                              : iLow(_Symbol, PERIOD_M15, 0) <= g_lvS1[g_cp] && px > g_lvS1[g_cp]))
        {
         onLevel = true;
         myLvl = (lv != 0) ? LvName(g_cp, lv) : (g_dir > 0 ? "R1" : "S1");
        }
     }
   int vetoI = -1;
   for(int i = 0; i < g_sisN; i++)
      if(g_sis[i].ev < 0)
        {
         vetoI = i;
         break;
        }
   // signal de corrélation : des paires de la famille rejettent une résistance / un support contre le 1×1
   g_sigN = 0;
   g_sigTxt = "";
   for(int i = 0; i < g_sisN; i++)
      if(g_sis[i].ev < 0 && (g_sis[i].evLvl == "R1" || g_sis[i].evLvl == "S1" || g_sis[i].evLvl == "R2" || g_sis[i].evLvl == "S2"))
        {
         g_sigN++;
         string who = (g_sis[i].cur == g_weak) ? Wk + " se réveille" : SN + " cède";
         if(g_sigN <= 2)
            g_sigTxt += (g_sigTxt == "" ? "" : " · ") + g_p[g_sis[i].p].name + " rejette " + g_sis[i].evLvl + " (" + who + ")";
        }
   g_veto = (g_sigN > 0);
   if(g_veto)
      g_sigTxt = (g_sigN >= 2 ? "Signal fort : " : "Attention : ") + g_sigTxt + (onLevel ? ", pendant que " + PN + " est sur " + myLvl + "." : ".");
   g_myLvl = myLvl;

   double Tn = g_gPct[G_TREND], Mo = g_gPct[G_MOM], Fo = g_gPct[G_FORCE], Co = g_gPct[G_CORR], Le = g_gPct[G_LEVEL];
   bool f3 = (RuleV("F3", 4) == 1);
   int c5a = RuleV("C5", 2), c5b = RuleV("C5", 3);
   bool isolated = (c5a != 0 && c5b != 0);
   bool sistersFollow = (c5a == 0 || c5b == 0);
   bool m4HTF = (RuleV("M4", 0) == 0 || RuleV("M4", 1) == 0);
   bool n5Bad = (RuleV("N5", 1) == 0 || RuleV("N5", 2) == 0 || RuleV("N5", 3) == 0);
   bool c3Bad = (RuleV("C3", 2) == 0);
   string dirTxt = (g_dir > 0) ? "achat" : "vente";

   // fenêtre de risque d'annonce (donnée par ForexAverage Fondamental)
   if(InpUseFond)
     {
      datetime tnow = TimeTradeServer();
      int cs[2];
      cs[0] = g_strong;
      cs[1] = g_weak;
      for(int q = 0; q < 2; q++)
        {
         string gn = "FAF_next_" + CCY[cs[q]], gl = "FAF_last_" + CCY[cs[q]];
         datetime tn = GlobalVariableCheck(gn) ? (datetime)GlobalVariableGet(gn) : 0;
         datetime tl = GlobalVariableCheck(gl) ? (datetime)GlobalVariableGet(gl) : 0;
         bool soon = (tn > tnow && tn - tnow <= InpNewsBefore * 60);
         bool just = (tl > 0 && tnow >= tl && tnow - tl <= InpNewsAfter * 60);
         if(soon || just)
           {
            g_vTitle = "ATTENDRE · ANNONCE";
            g_vCode = 2;
            g_vCol = C_WARN; g_vBg = C_WARN_BG; g_vBd = C_LINE;
            g_vLine = soon ? "Annonce forte sur le " + CCY[cs[q]] + " dans " + IntegerToString((int)((tn - tnow) / 60) + 1) + " min : ne pas entrer avant."
                           : "Annonce forte sur le " + CCY[cs[q]] + " publiée il y a " + IntegerToString((int)((tnow - tl) / 60)) + " min : laisser le marché digérer.";
            g_profile = "Fenêtre de risque d'annonce : " + IntegerToString(InpNewsBefore) + " min avant, " + IntegerToString(InpNewsAfter) + " min après.";
            g_chg1 = "▲ Le verdict technique revient à la fin de la fenêtre de risque.";
            g_chg2 = "";
            return;
           }
        }
     }
   bool fondOk = (g_phase[0] <= 1 && g_phase[1] <= 1);
   bool courtContr = (g_phase[2] == 2 || g_phase[3] == 2);
   bool inv = (g_phase[1] == 3 || g_phase[2] == 3);
   if(!f3)
     {
      if(sistersFollow && (Mo < 40 || inv) && (n5Bad || m4HTF || g_phase[2] == 3))
        {
         g_vTitle = "RETOURNEMENT POSSIBLE";
         g_vCode = 3;
         g_vCol = C_BEAR; g_vBg = C_BEAR_BG; g_vBd = C_BEAR_BD;
         g_vLine = "Le duel ne tient plus, les sœurs reculent avec la paire et le momentum s'éteint.";
        }
      else
        {
         g_vTitle = "PAS D'OPPORTUNITÉ";
         g_vCode = 4;
         g_vCol = C_T2; g_vBg = C_HEAD; g_vBd = C_LINE;
         g_vLine = "Duel non tenu : " + SN + " " + IntegerToString(g_wins[g_strong]) + "/7, " + Wk + " " + IntegerToString(g_wins[g_weak]) + "/7.";
        }
      g_profile = "Le duel décide : sans duel tenu, pas de continuation à chercher sur " + PN + ".";
      g_chg1 = "▲ Il faut " + SN + " ≥ 6/7 et " + Wk + " ≤ 1/7 (" + g_gridTag + ").";
      g_chg2 = "";
      return;
     }
   bool room = (RuleV("N7", 4) == 1);
   if(Tn >= 70 && Fo >= 80 && Co >= 70 && Mo >= 60 && Le >= 60 && !room)
     {
      g_vTitle = "ATTENDRE · PAS DE PLACE";
      g_vCode = 2;
      g_vCol = C_WARN; g_vBg = C_WARN_BG; g_vBd = C_LINE;
      g_vLine = "Tout est aligné, mais le prochain niveau (" + Num(g_room, 1) + " p) est plus près que le stop (" + Num(g_risk, 1) + " p).";
      g_profile = "Le mouvement est fait : il reste moins de place que de risque.";
      g_chg1 = "▲ Un repli qui redonne de la place, ou la cassure du niveau avec une nouvelle structure.";
      g_chg2 = "";
      return;
     }
   if(Tn >= 70 && Fo >= 80 && Co >= 70 && Mo >= 60 && Le >= 60)
     {
      g_vTitle = "CONTINUATION";
      g_vCode = 0;
      g_vCol = C_BULL; g_vBg = C_BULL_BG; g_vBd = C_BULL_BD;
      g_vLine = "Tous les groupes sont d'accord : " + SN + " monte et " + Wk + " baisse partout. Entrée " + dirTxt + " à la cassure M3.";
      g_profile = "Impulsion de devises : tendance, force, sœurs, momentum et place vont dans le même sens.";
      g_chg1 = "▼ Une paire de la famille qui rejette une résistance / un support contre nous allume le signal de corrélation.";
      g_chg2 = (nxt != 0) ? "▼ Prochain mur : " + LvName(g_cp, nxt) + " à " + Num(dist / PipOf(_Symbol), 1) + " pips." : "";
      return;
     }
   if(Tn >= 70 && Fo >= 60 && Co >= 60 && isolated && (Mo < 50 || Le < 50))
     {
      g_vTitle = "ATTENDRE UN REPLI";
      g_vCode = 1;
      g_vCol = C_WARN; g_vBg = C_WARN_BG; g_vBd = C_LINE;
      g_vLine = "Le fond et le camp sont bons, mais " + (Mo < 50 ? "le momentum faiblit" : "la place manque") + ". Ne pas entrer ici.";
      g_profile = (fondOk && courtContr)
                  ? "Contraction en M15/M5 sous un fond H4/H1 en expansion, sœurs qui tiennent : c'est un repli dans la tendance."
                  : "Tendance, force et corrélation hautes ; " + (Mo < 50 ? "momentum" : "place") + " bas ; recul isolé : c'est un repli dans la tendance.";
      g_chg1 = "▲ Reprise : histogramme M5 qui repart et clôture M3 au-delà du dernier sommet (achat) ou creux (vente).";
      g_chg2 = "▼ Si les sœurs se mettent à reculer avec la paire, ou au-delà de 61,8 % : retournement.";
      return;
     }
   if((sistersFollow || c3Bad) && (Mo < 40 || inv) && (n5Bad || m4HTF || g_phase[2] == 3))
     {
      g_vTitle = "RETOURNEMENT POSSIBLE";
      g_vCode = 3;
      g_vCol = C_BEAR; g_vBg = C_BEAR_BG; g_vBd = C_BEAR_BD;
      g_vLine = "Les sœurs ne suivent plus, le momentum s'éteint et un niveau rejette.";
      g_profile = "Le recul n'est pas isolé : c'est toute la devise qui se retourne, pas seulement " + PN + ".";
      g_chg1 = "▲ La lecture redevient bonne si les sœurs reprennent notre sens sur 15 min.";
      g_chg2 = "";
      return;
     }
   g_vTitle = "ATTENDRE";
   g_vCode = 2;
   g_vCol = C_WARN; g_vBg = C_HEAD; g_vBd = C_LINE;
   g_vLine = "Le duel tient, mais les groupes n'ont pas de dessin clair.";
   g_profile = "Tendance " + Num(Tn, 0) + " %, momentum " + Num(Mo, 0) + " %, force " + Num(Fo, 0) + " %, corrélation " + Num(Co, 0) + " %, niveaux " + Num(Le, 0) + " %.";
   g_chg1 = (Tn < 70) ? "▲ Il manque l'accord du fond : la tendance H4/H1 doit suivre." : "▲ Il manque l'accord des sœurs ou du momentum.";
   g_chg2 = "";
  }

//==================================================================
//  v1.10 · CONTEXTE, SOURCE DU MOUVEMENT, CONCLUSION, MÉMOIRE
//==================================================================
void BuildContext()
  {
   int t1h4 = RuleV("T1", 0), t1h1 = RuleV("T1", 1), t3h4 = RuleV("T3", 0), t3h1 = RuleV("T3", 1);
   int t4h1 = RuleV("T4", 1), t3m15 = RuleV("T3", 2);
   bool fond = (t1h4 == 1 && t1h1 == 1) && (t3h4 == 1 || t3h1 == 1);
   bool fondContre = (t1h4 == 0 && t1h1 == 0);
   bool m4htf = (RuleV("M4", 0) == 0 || RuleV("M4", 1) == 0);
   bool shortExp = (g_phase[2] <= 1 && g_phase[3] <= 1);
   bool shortContr = (g_phase[2] >= 2 || g_phase[3] >= 2);
   if(t1h4 == 1 && (t4h1 == 0 || g_phase[1] == 3))
     {
      g_ctx = 3;
      g_ctxWhy = "Le fond H4 tient, mais H1 " + (t4h1 == 0 ? "a cassé sa structure" : "est passé en inversion") + " : le marché hésite.";
     }
   else if(fond && g_adrUsed >= InpAdrMax && g_phase[1] >= 2 && (g_phase[2] >= 2 || m4htf))
     {
      g_ctx = 5;
      g_ctxWhy = "Grande journée (ADR " + Num(g_adrUsed, 0) + " %) et momentum H1/M15 qui se contracte" + (m4htf ? ", divergence sur le fond." : ".");
     }
   else if(fond && g_phase[1] <= 1 && shortExp && t3m15 == 1)
      {
      g_ctx = 4;
      g_ctxWhy = "Toutes les UT poussent : fond en expansion, élan court en expansion, structure M15 dans le sens.";
     }
   else if(fond && shortContr && t4h1 != 0)
     {
      g_ctx = 1;
      g_ctxWhy = "Fond H4/H1 dans le sens, élan M15/M5 en contraction, structure Dow H1 intacte.";
     }
   else if(fond)
     {
      g_ctx = 0;
      g_ctxWhy = "Fond H4/H1 dans le sens du duel, sans excès ni contraction marquée.";
     }
   else if(t3h4 == 0 && t3h1 == 0 && !fondContre)
     {
      g_ctx = 2;
      g_ctxWhy = "Ni sommets ni creux ordonnés en H4 et H1 : le prix tourne en rond.";
     }
   else
     {
      g_ctx = 6;
      g_ctxWhy = fondContre ? "Le fond H4/H1 va contre le sens du duel." : "Les unités de temps ne racontent pas la même histoire.";
     }
  }

// score fondamental (ForexAverage Fondamental) ajouté à la lecture du contexte
void AddFondContext()
  {
   if(!InpUseFond || !GlobalVariableCheck("FAF_score_" + CCY[g_strong]) || !GlobalVariableCheck("FAF_score_" + CCY[g_weak]))
      return;
   double fs = GlobalVariableGet("FAF_score_" + CCY[g_strong]), fw = GlobalVariableGet("FAF_score_" + CCY[g_weak]);
   double d = fs - fw;
   string sup = (d > 40) ? "appui fort" : (d > 10 ? "appui modéré" : (d < -10 ? "fondamental contraire" : "fondamental neutre"));
   g_ctxWhy += " Fondamental : " + CCY[g_strong] + " " + SNum(fs, 0) + " / " + CCY[g_weak] + " " + SNum(fw, 0) + " (" + sup + ").";
  }

void BuildSource()
  {
   double sS = 0, sW = 0;
   int cS = 0, cW = 0;
   g_srcSn = 0;
   g_srcWn = 0;
   for(int i = 0; i < g_sisN; i++)
     {
      double v = g_sis[i].ch15;          // + = dans notre sens (forte qui monte, faible qui baisse)
      if(g_sis[i].cur == g_strong)
        {
         sS += v;
         cS++;
         if(v > 0)
            g_srcSn++;
        }
      else
        {
         sW += v;
         cW++;
         if(v > 0)
            g_srcWn++;
        }
     }
   g_srcS = (cS > 0) ? sS / cS : 0;
   g_srcW = (cW > 0) ? sW / cW : 0;
   string SN = CCY[g_strong], WN = CCY[g_weak];
   if(g_srcS > 0 && g_srcW > 0)
     {
      if(g_srcS >= 1.5 * g_srcW)
         g_srcLine = "Le mouvement vient surtout de " + SN + " qui pousse.";
      else if(g_srcW >= 1.5 * g_srcS)
         g_srcLine = "Le mouvement vient surtout de " + WN + " qui cède.";
      else
         g_srcLine = "Le mouvement vient des deux devises à la fois.";
     }
   else if(g_srcS > 0)
      g_srcLine = SN + " pousse, mais " + WN + " reprend son souffle : un recul viendrait de " + WN + ", pas d'un " + SN + " qui faiblit.";
   else if(g_srcW > 0)
      g_srcLine = WN + " cède, mais " + SN + " souffle : un recul viendrait de " + SN + ".";
   else
      g_srcLine = "Les deux devises reculent sur 15 min : le camp marque une pause partout.";
  }

string StripArrow(string t)
  {
   if(StringFind(t, "▲ ") == 0 || StringFind(t, "▼ ") == 0)
      t = StringSubstr(t, 2);
   return t;
  }

void ConclusionSignal()
  {
   if(g_veto)
      g_altT = g_sigTxt + " " + g_altT;
  }

void BuildConclusion()
  {
   string PN = g_p[g_cp].name, SN = CCY[g_strong], WN = CCY[g_weak], dg = "";
   string dirT = (g_dir > 0) ? "achat" : "vente";
   MqlTick tk;
   SymbolInfoTick(_Symbol, tk);
   double nxt = 0;
   NextLevel(tk.bid, nxt);
   string lvT = (nxt != 0) ? LvName(g_cp, nxt) + " (" + Num(nxt, _Digits) + ")" : "le prochain niveau";
   string guardT = (g_guard[1] > 0) ? Num(g_guard[1], _Digits) : "le dernier " + string(g_dir > 0 ? "creux" : "sommet") + " H1";
   g_domP = -1;
   g_altP = -1;
   switch(g_vCode)
     {
      case 0:
         g_domT = "Continuation : " + SN + " monte et " + WN + " baisse partout, vers " + lvT + ".";
         g_altT = "Le camp s'essouffle et le prix marque une pause avant " + lvT + ".";
         g_invT = "Clôture H1 au-delà de " + guardT + ", ou une sœur qui rejette un niveau contre nous (veto).";
         g_oppT = "Oui : " + dirT + " à la cassure M3.";
         g_domP = g_conv;
         g_altP = 100 - g_conv;
         break;
      case 1:
        {
         string zone = g_hasFib ? Num(g_fib38, _Digits) + "–" + Num(g_fib50, _Digits) + " (38–50 %)" : "la zone de repli";
         g_domT = "Repli dans la tendance, puis reprise depuis " + zone + ", avec " + SN + " toujours en tête.";
         g_altT = "Les sœurs se mettent à reculer avec la paire : le repli devient retournement.";
         g_invT = (g_hasFib ? Num(g_fib618, _Digits) + " cassé (61,8 %)" : guardT + " cassé") + ", ou une sœur qui rejette un niveau contre nous.";
         g_oppT = "Pas maintenant : " + dirT + " seulement à la reprise M3 dans la zone.";
         g_domP = g_conv;
         g_altP = 100 - g_conv;
         break;
        }
      case 5:
         g_domT = "Rejet probable sur " + g_myLvl + " : le reste du marché contredit la continuation.";
         g_altT = "Le veto se lève et la continuation reprend.";
         g_invT = StripArrow(g_chg1);
         g_oppT = "Non : ne pas entrer tant que le veto est actif.";
         break;
      case 3:
         g_domT = "Retournement : " + WN + " se réveille et " + SN + " faiblit sur leurs sœurs.";
         g_altT = "Correction profonde, puis reprise de la tendance.";
         g_invT = "Retour au-delà de l'extrême du jour (" + Num(g_ext, _Digits) + ") avec des sœurs qui repartent dans le sens du duel.";
         g_oppT = "Non, pas dans le sens du duel.";
         g_domP = 100 - g_conv;
         g_altP = g_conv;
         break;
      case 4:
         g_domT = "Pas de mouvement exploitable sur " + PN + ".";
         g_altT = "Le duel se renforce et la paire entre dans la grille.";
         g_invT = "—";
         g_oppT = "Non : " + StripArrow(g_chg1);
         break;
      default:
         g_domT = "Le duel tient, mais le contexte est « " + CTXN[g_ctx] + " » : les groupes doivent s'aligner.";
         g_altT = "Les groupes s'alignent et la continuation se confirme.";
         g_invT = "—";
         g_oppT = "Pas encore : " + StripArrow(g_chg1);
         break;
     }
  }

void AddChg(const int dir, const string t)
  {
   if(g_chgN >= 3)
      return;
   g_chgDir[g_chgN] = dir;
   g_chgTxt[g_chgN] = t;
   g_chgN++;
  }

// compare la lecture de cette bougie avec celle de la bougie précédente
void DiffSnap()
  {
   g_chgN = 0;
   if(!g_prev.ok)
      AddChg(0, "Première lecture : pas encore de bougie précédente à comparer.");
   else
     {
      if(g_prev.veto != g_veto)
         AddChg(g_veto ? -1 : 1, g_veto ? "Signal de corrélation : " + g_sigTxt : "Le signal de corrélation s'éteint.");
      if(g_prev.verdict != g_vTitle)
         AddChg(0, "Verdict : " + g_prev.verdict + " → " + g_vTitle + ".");
      if(g_prev.ctx != g_ctx)
         AddChg(0, "Contexte : " + CTXN[g_prev.ctx] + " → " + CTXN[g_ctx] + ".");
      int ord[4] = {1, 2, 0, 3};
      for(int j = 0; j < 4; j++)
        {
         int k = ord[j];
         if(g_prev.phase[k] != g_phase[k])
            AddChg(g_phase[k] < g_prev.phase[k] ? 1 : -1, TFN[k] + " passe de " + PHN[g_prev.phase[k]] + " à " + PHN[g_phase[k]] + ".");
        }
      if(MathAbs(g_srcWn - g_prev.wOk) >= 2)
         AddChg(g_srcWn > g_prev.wOk ? 1 : -1, "Sœurs de " + CCY[g_weak] + " qui confirment : " + IntegerToString(g_srcWn) + " sur 6 (avant : " + IntegerToString(g_prev.wOk) + ").");
      if(MathAbs(g_srcSn - g_prev.sOk) >= 2)
         AddChg(g_srcSn > g_prev.sOk ? 1 : -1, "Sœurs de " + CCY[g_strong] + " qui confirment : " + IntegerToString(g_srcSn) + " sur 6 (avant : " + IntegerToString(g_prev.sOk) + ").");
      for(int gI = 0; gI < 5; gI++)
         if(MathAbs(g_gPct[gI] - g_prev.pct[gI]) >= 15)
            AddChg(g_gPct[gI] > g_prev.pct[gI] ? 1 : -1, GRN[gI] + " : " + Num(g_prev.pct[gI], 0) + " % → " + Num(g_gPct[gI], 0) + " %.");
      if(g_chgN == 0)
         AddChg(0, "Rien d'important n'a changé depuis la dernière bougie : la lecture tient.");
     }
   g_prev.ok = true;
   g_prev.verdict = g_vTitle;
   g_prev.ctx = g_ctx;
   for(int gI = 0; gI < 5; gI++)
      g_prev.pct[gI] = g_gPct[gI];
   for(int k = 0; k < 4; k++)
      g_prev.phase[k] = g_phase[k];
   g_prev.sOk = g_srcSn;
   g_prev.wOk = g_srcWn;
   g_prev.veto = g_veto;
  }

//==================================================================
//  v1.30 · TRENDLINE DE LA CORRECTION
//  Achat : la ligne relie les deux derniers sommets descendants de la correction (M5),
//  depuis le sommet de l'impulsion. Vente : les deux derniers creux montants.
//  Entrée : première clôture M5 au-delà de la ligne. Stop : sous le creux de la correction.
//==================================================================
#define LPFX "FAAL_"
bool     g_tlVisible = true;          // lignes visibles ou cachées (bouton « Lignes »)
string   g_lnTxt[4];
int      g_lnOk[4];                   // 1 pour notre idée, -1 contre, 0 absente
double   g_lnPx[4];
int      g_lnPro = 0, g_lnCon = 0;
double   g_tlStop = 0;                // stop au-delà du creux de la correction (cassure de trendline)
string   g_plan1 = "", g_plan2 = "", g_plan3 = "";
string   g_zone1 = "", g_zone2 = "", g_zone3 = "";
string   g_ten[7];
// lecture du niveau de la paire (remplie par BuildTenue)
bool   g_tnOk = false, g_tnHas = false, g_tnIso = false;
int    g_tnChance = 0;
string g_tnLvl = "";

// règle du groupe (v1.94)
#define GR_MAX 13
struct GrpRow
  {
   int      p;        // paire
   int      dir;      // sens attendu pour cette paire (+1 achat / -1 vente)
   string   lvl;      // nom du niveau
   double   lv;       // prix du niveau
   int      st;       // 0 en route · 1 sur le niveau · 2 a tenu · 3 a cédé
   datetime t;        // heure de la réaction (ou de l'arrivée)
   double   dist;     // distance au niveau en ATR M15 (en route)
   int      age;      // bougies M5 depuis la réaction
  };
GrpRow   g_cg[2][7];          // [devise de base, devise de cotation][paires]
int      g_cgN[2], g_cgH[2], g_cgB[2], g_cgOn[2], g_cgFirst[2], g_cgCcy[2], g_cgSgn[2];
int      g_grPct = -1;
// conclusion en avance (v1.96) : duel + niveaux des paires des deux devises
int      g_avCode = 1;                // 0 continuation · 1 attendre · 2 retournement
string   g_avTitle = "", g_avWhy = "", g_avDuel = "";
color    g_avCol = clrSilver;
string   g_grRule = "", g_grHead = "";
color    g_grCol = clrSilver;
color    g_tenueCol = clrSilver;
color    g_zoneCol = C_T2;
color    g_planCol = C_T2;
string TLGV() { return "FAA_tl_" + IntegerToString((long)ChartID()); }
int      g_tlState = 0;
string   g_tlLine1 = "", g_tlLine2 = "";
color    g_tlCol = C_T2;
bool     g_tlValid = false, g_tlInit = false;
datetime g_tlKey = 0, g_tlAlertKey = 0;

double HiO(const int i) { return (g_dir > 0) ? g_tf[3].r[i].high : -g_tf[3].r[i].low; }
double LoO(const int i) { return (g_dir > 0) ? g_tf[3].r[i].low : -g_tf[3].r[i].high; }
double ClO(const int i) { return g_dir * g_tf[3].r[i].close; }

void TLDraw(const string n, const datetime t1, const double p1, const datetime t2, const double p2, const color c,
            const ENUM_LINE_STYLE style, const int width, const bool editable)
  {
   if(!g_tlVisible)
     {
      ObjectDelete(0, n);
      return;
     }
   bool exists = (ObjectFind(0, n) >= 0);
   if(exists && ObjectGetInteger(0, n, OBJPROP_SELECTED))   // tu es en train de la prendre : on n'y touche pas
      return;
   if(!exists)
      ObjectCreate(0, n, OBJ_TREND, 0, t1, p1, t2, p2);
   else
     {
      ObjectMove(0, n, 0, t1, p1);
      ObjectMove(0, n, 1, t2, p2);
     }
   ObjectSetInteger(0, n, OBJPROP_COLOR, c);
   ObjectSetInteger(0, n, OBJPROP_STYLE, style);
   ObjectSetInteger(0, n, OBJPROP_WIDTH, width);
   ObjectSetInteger(0, n, OBJPROP_RAY_RIGHT, false);       // segment fini, pas de ligne infinie
   ObjectSetInteger(0, n, OBJPROP_RAY_LEFT, false);
   ObjectSetInteger(0, n, OBJPROP_SELECTABLE, editable);
   ObjectSetInteger(0, n, OBJPROP_HIDDEN, !editable);
   ObjectSetInteger(0, n, OBJPROP_BACK, true);
  }

void TLClear() { ObjectsDeleteAll(0, LPFX); }

//==================================================================
//  v1.60 · MOTEUR DES TRENDLINES
//  1. Pivots adaptatifs : ZigZag en ATR (un sommet est confirmé quand le prix
//     s'en éloigne d'au moins X ATR), donc pas de faux pivots dans le bruit.
//  2. Meilleure ligne : toutes les paires de pivots récents sont testées ; on garde
//     la ligne qu'aucune clôture ne traverse, qui a le plus de contacts, la plus longue
//     et la plus récente.
//  3. Cassure confirmée (clôture au-delà d'au moins X ATR), retest, fausse cassure.
//==================================================================
struct TLine
  {
   bool   ok;
   int    type;      // -1 ligne des creux (support), +1 ligne des sommets (résistance)
   int    i1;        // premier point d'ancrage
   double v1, slope; // prix au premier point, pente par bougie
   int    touches;   // nombre de pivots qui touchent la ligne
   int    status;    // 0 tient, 1 cassée, 2 cassée puis retestée, 3 fausse cassure
   int    brk;       // bougie de la cassure (-1 aucune)
   double now;       // valeur de la ligne sur la bougie en cours
  };

int    g_pvI[], g_pvT[];
double g_pvV[];
int    g_pvN = 0;

void PvAdd(const int t, const int i, const double v)
  {
   ArrayResize(g_pvI, g_pvN + 1, 64);
   ArrayResize(g_pvT, g_pvN + 1, 64);
   ArrayResize(g_pvV, g_pvN + 1, 64);
   g_pvT[g_pvN] = t;
   g_pvI[g_pvN] = i;
   g_pvV[g_pvN] = v;
   g_pvN++;
  }

// ZigZag en ATR sur l'UT k, de la bougie from à la bougie to (clôturées)
int ZigZag(const int k, const int from, const int to, const double thrAtr)
  {
   g_pvN = 0;
   if(to - from < 3)
      return 0;
   int dirz = 0, hI = from, lI = from;
   double hV = g_tf[k].r[from].high, lV = g_tf[k].r[from].low;
   for(int i = from + 1; i <= to; i++)
     {
      double thr = thrAtr * g_tf[k].atr[i], h = g_tf[k].r[i].high, l = g_tf[k].r[i].low;
      if(dirz >= 0 && h > hV)
        {
         hV = h;
         hI = i;
        }
      if(dirz <= 0 && l < lV)
        {
         lV = l;
         lI = i;
        }
      if(dirz >= 0 && i > hI && hV - l >= thr)
        {
         PvAdd(1, hI, hV);                  // sommet confirmé
         dirz = -1;
         lI = hI + 1;
         lV = g_tf[k].r[lI].low;
         for(int q = hI + 1; q <= i; q++)
            if(g_tf[k].r[q].low < lV)
              {
               lV = g_tf[k].r[q].low;
               lI = q;
              }
        }
      else if(dirz <= 0 && i > lI && h - lV >= thr)
        {
         PvAdd(-1, lI, lV);                 // creux confirmé
         dirz = 1;
         hI = lI + 1;
         hV = g_tf[k].r[hI].high;
         for(int q = lI + 1; q <= i; q++)
            if(g_tf[k].r[q].high > hV)
              {
               hV = g_tf[k].r[q].high;
               hI = q;
              }
        }
     }
   return g_pvN;
  }

double TLAt(const TLine &L, const int t) { return L.v1 + L.slope * (t - L.i1); }

// meilleure ligne de type `type` à partir de la bougie `from` ; slopeSign : 0 libre, -1 doit descendre, +1 doit monter
TLine BestLine(const int k, const int type, const int from, const int c, const int extraI, const double extraV, const int slopeSign)
  {
   TLine B;
   B.ok = false;
   B.touches = 0;
   B.status = 0;
   B.brk = -1;
   int idx[];
   double val[];
   int m = 0;
   if(extraI >= 0)
     {
      ArrayResize(idx, 1);
      ArrayResize(val, 1);
      idx[0] = extraI;
      val[0] = extraV;
      m = 1;
     }
   for(int p = 0; p < g_pvN; p++)
      if(g_pvT[p] == type && g_pvI[p] >= from && g_pvI[p] != extraI)
        {
         ArrayResize(idx, m + 1);
         ArrayResize(val, m + 1);
         idx[m] = g_pvI[p];
         val[m] = g_pvV[p];
         m++;
        }
   int st = MathMax(0, m - InpPivMax);
   double best = -1e9;
   int span = MathMax(1, c - from + 1);
   for(int a = st; a < m - 1; a++)
      for(int b = a + 1; b < m; b++)
        {
         int i1 = idx[a], i2 = idx[b];
         if(i2 <= i1 || i2 > c - 1)
            continue;
         double slope = (val[b] - val[a]) / (i2 - i1);
         if(slopeSign != 0 && slopeSign * slope <= 0)
            continue;
         int end = MathMax(i2, c - InpRecentBars);
         bool ok = true;
         for(int t = i1; t <= end && ok; t++)
           {
            double ln = val[a] + slope * (t - i1), cl = g_tf[k].r[t].close, tol = InpCrossAtr * g_tf[k].atr[t];
            if((type < 0 && cl < ln - tol) || (type > 0 && cl > ln + tol))
               ok = false;
           }
         if(!ok)
            continue;
         int touches = 0, lastT = i1;
         for(int q = st; q < m; q++)
           {
            if(idx[q] < i1 || idx[q] > end)
               continue;
            double ln = val[a] + slope * (idx[q] - i1);
            if(MathAbs(val[q] - ln) <= InpTouchAtr * g_tf[k].atr[idx[q]])
              {
               touches++;
               lastT = MathMax(lastT, idx[q]);
              }
           }
         double score = touches * 10.0 + 5.0 * (end - i1) / span - 5.0 * (c - lastT) / span;
         if(score > best)
           {
            best = score;
            B.ok = true;
            B.type = type;
            B.i1 = i1;
            B.v1 = val[a];
            B.slope = slope;
            B.touches = touches;
           }
        }
   if(!B.ok)
      return B;
   // cassure confirmée, retest, fausse cassure (seulement dans les dernières bougies)
   int end0 = MathMax(B.i1 + 1, c - InpRecentBars);
   for(int t = end0 + 1; t <= c; t++)
     {
      double ln = TLAt(B, t), cl = g_tf[k].r[t].close, a = g_tf[k].atr[t];
      if((type < 0 && cl < ln - InpBreakAtr * a) || (type > 0 && cl > ln + InpBreakAtr * a))
        {
         B.brk = t;
         break;
        }
     }
   if(B.brk >= 0)
     {
      B.status = 1;
      bool touched = false;
      for(int t = B.brk + 1; t <= c; t++)
        {
         double ln = TLAt(B, t), a = g_tf[k].atr[t];
         if((type < 0 && g_tf[k].r[t].high >= ln - InpTouchAtr * a) || (type > 0 && g_tf[k].r[t].low <= ln + InpTouchAtr * a))
            touched = true;
        }
      double lc = TLAt(B, c), clc = g_tf[k].r[c].close, ac = g_tf[k].atr[c];
      if((type < 0 && clc > lc + InpCrossAtr * ac) || (type > 0 && clc < lc - InpCrossAtr * ac))
         B.status = 3;                       // le prix est revenu de l'autre côté : fausse cassure
      else if(touched && ((type < 0 && clc < lc - InpBreakAtr * ac) || (type > 0 && clc > lc + InpBreakAtr * ac)))
         B.status = 2;                       // cassée, retestée, et repartie
     }
   B.now = TLAt(B, g_tf[k].n - 1);
   return B;
  }

string TLStatus(const int s)
  {
   if(s == 1) return "cassée";
   if(s == 2) return "cassée + retest";
   if(s == 3) return "fausse cassure";
   return "tient";
  }

void BuildTrendline()
  {
   g_tlStop = 0;
   g_tlValid = false;
   g_tlState = 0;
   g_tlCol = C_T2;
   g_tlLine2 = "";
   if(!g_tf[3].ok || g_cp < 0)
     {
      TLClear();
      g_tlLine1 = "Données M5 indisponibles.";
      return;
     }
   int n = g_tf[3].n, c = n - 2, dg = _Digits;
   double pp = PipOf(_Symbol), a15 = g_atr15[g_cp], ouvO = g_dir * g_lvOuv[g_cp];
   datetime d0 = iTime(_Symbol, PERIOD_D1, 0);
   int s0 = -1;
   for(int i = 0; i < n; i++)
      if(g_tf[3].r[i].time >= d0)
        {
         s0 = i;
         break;
        }
   if(s0 < 0 || c - s0 < 10)
     {
      TLClear();
      g_tlLine1 = "Pas encore assez de bougies M5 aujourd'hui.";
      return;
     }
   int pk = s0;
   for(int i = s0; i <= c; i++)
      if(HiO(i) > HiO(pk))
         pk = i;
   double ext = HiO(pk), imp = ext - ouvO;
   if(imp < InpImpulseAtr * a15)
     {
      TLClear();
      g_tlLine1 = "Pas d'impulsion nette depuis l'ouverture (" + Num(imp / pp, 1) + " p) : rien à corriger.";
      return;
     }
   if(pk > c - 3)
     {
      TLClear();
      g_tlState = 1;
      g_tlLine1 = "Le prix fait un nouvel extrême : pas de correction, pas de trendline.";
      return;
     }
   int lk = pk + 1;
   for(int i = pk + 1; i <= c; i++)
      if(LoO(i) < LoO(lk))
         lk = i;
   double low = LoO(lk), retr = (ext - low) / imp;
   if(retr < InpTLRetrMin / 100.0)
     {
      TLClear();
      g_tlState = 1;
      g_tlLine1 = "Correction légère (" + Num(retr * 100, 0) + " %) : attendre au moins " + Num(InpTLRetrMin, 0) + " %.";
      return;
     }
   if(retr > InpTLRetrMax / 100.0)
     {
      TLClear();
      g_tlState = 2;
      g_tlCol = C_BEAR;
      g_tlLine1 = "Correction trop profonde (" + Num(retr * 100, 0) + " %) : la tendance du jour est en doute.";
      return;
     }
   // meilleure ligne de la correction : sommets (achat) ou creux (vente), qui va contre la tendance
   int type = (g_dir > 0) ? 1 : -1;
   ZigZag(3, pk, c, InpPivAtrCorr);
   double peakPx = (g_dir > 0) ? g_tf[3].r[pk].high : g_tf[3].r[pk].low;
   TLine L = BestLine(3, type, pk, c, pk, peakPx, -g_dir);
   if(!L.ok)
     {
      TLClear();
      g_tlState = 3;
      g_tlCol = C_WARN;
      g_tlLine1 = "Correction de " + Num(retr * 100, 0) + " % : en attente d'un 2e " + string(g_dir > 0 ? "sommet plus bas" : "creux plus haut") + " pour tracer la ligne.";
      return;
     }
   TLDraw(LPFX + "tl", g_tf[3].r[L.i1].time, L.v1, g_tf[3].r[n - 1].time, L.now, InpTLColor, STYLE_SOLID, 2, true);
   ObjectSetString(0, LPFX + "tl", OBJPROP_TOOLTIP, "Correction · " + IntegerToString(L.touches) + " contacts · " + TLStatus(L.status));
   if(L.status == 0 || L.status == 3)
     {
      ObjectDelete(0, LPFX + "sl");
      ObjectDelete(0, LPFX + "tp");
      g_tlState = 4;
      g_tlCol = C_WARN;
      g_tlLine1 = "Trendline (" + IntegerToString(L.touches) + " contacts) · correction " + Num(retr * 100, 0) + " %"
                  + (L.status == 3 ? " · fausse cassure, la ligne tient" : "") + " · cassure " + string(g_dir > 0 ? "au-dessus" : "au-dessous") + " de " + Num(L.now, dg);
      g_tlLine2 = "Stop prévu au-delà du creux de la correction : " + Num(g_dir * low - g_dir * 2 * pp, dg);
      return;
     }
   // cassure confirmée (ou cassure + retest)
   int kb = L.brk;
   double cLow = (g_dir > 0) ? g_tf[3].r[pk].low : g_tf[3].r[pk].high;
   for(int i = pk; i <= kb; i++)
      cLow = (g_dir > 0) ? MathMin(cLow, g_tf[3].r[i].low) : MathMax(cLow, g_tf[3].r[i].high);
   double entry = g_tf[3].r[kb].close, stop = cLow - g_dir * 2 * pp, risk = g_dir * (entry - stop);
   g_tlStop = stop;
   double Lv[6];
   Lv[0] = g_lvR1[g_cp]; Lv[1] = g_lvS1[g_cp]; Lv[2] = g_lvR2[g_cp]; Lv[3] = g_lvS2[g_cp]; Lv[4] = g_lvP[g_cp]; Lv[5] = g_lvOuv[g_cp];
   double tp = 0;
   for(int q = 0; q < 6; q++)
     {
      double dq = g_dir * (Lv[q] - entry);
      if(dq >= InpNextAtr * a15 && (tp == 0 || dq < g_dir * (tp - entry)))
         tp = Lv[q];
     }
   double rr = (tp != 0 && risk > 0) ? g_dir * (tp - entry) / risk : 0;
   bool duel = (RuleV("F3", 4) == 1);
   bool fond = (RuleV("T1", 0) == 1 && RuleV("T1", 1) == 1 && RuleV("T4", 1) != 0);
   string why = "";
   if(!duel)
      why += "duel non tenu";
   if(!fond)
      why += (why == "" ? "" : ", ") + string("fond H4/H1 pas d'accord");
   if(rr < InpTLMinRR)
      why += (why == "" ? "" : ", ") + string("gain / risque 1:") + Num(rr, 1) + " < 1:" + Num(InpTLMinRR, 1);
   g_tlState = 5;
   g_tlValid = (why == "");
   g_tlKey = g_tf[3].r[kb].time;
   g_tlCol = g_tlValid ? C_BULL : C_WARN;
   string dirT = (g_dir > 0) ? "ACHAT" : "VENTE";
   string how = (L.status == 2) ? "cassure + retest" : "cassure confirmée";
   g_tlLine1 = g_tlValid ? dirT + " valide · " + how + " (" + IntegerToString(L.touches) + " contacts) à " + Num(entry, dg) : "Cassure de la ligne, mais " + why + ".";
   g_tlLine2 = "Stop " + Num(stop, dg) + " (" + Num(risk / pp, 1) + " p) · TP " + (tp != 0 ? LvName(g_cp, tp) + " " + Num(tp, dg) : "aucun niveau") + " · gain / risque 1:" + Num(rr, 1);
   datetime t1 = g_tf[3].r[kb].time, t2 = t1 + 7200;
   TLDraw(LPFX + "sl", t1, stop, t2, stop, clrTomato, STYLE_DOT, 1, false);
   if(tp != 0)
      TLDraw(LPFX + "tp", t1, tp, t2, tp, clrMediumSeaGreen, STYLE_DOT, 1, false);
   else
      ObjectDelete(0, LPFX + "tp");
  }

// trendlines de tendance H1 et M15 : meilleure ligne des creux (support) et meilleure ligne des sommets (résistance)
void BuildTrendLines()
  {
   g_lnPro = 0;
   g_lnCon = 0;
   for(int s = 0; s < 4; s++)
     {
      g_lnOk[s] = 0;
      g_lnTxt[s] = "";
      g_lnPx[s] = 0;
     }
   if(!InpTLTrend)
     {
      for(int s = 0; s < 4; s++)
         ObjectDelete(0, LPFX + "tr" + IntegerToString(s));
      return;
     }
   int tfk[2] = {1, 2};
   for(int t = 0; t < 2; t++)
     {
      int k = tfk[t];
      if(!g_tf[k].ok)
         continue;
      int n = g_tf[k].n, c = n - 2, from = MathMax(1, c - 250);
      ZigZag(k, from, c, InpPivAtr);
      for(int side = 0; side < 2; side++)
        {
         int slot = t * 2 + side, type = (side == 0) ? -1 : 1;
         string nm = LPFX + "tr" + IntegerToString(slot);
         TLine L = BestLine(k, type, from, c, -1, 0, 0);
         if(!L.ok)
           {
            ObjectDelete(0, nm);
            continue;
           }
         bool rising = (L.slope > 0), broken = (L.status == 1 || L.status == 2);
         int sig = broken ? (type < 0 ? -1 : 1) : (rising ? 1 : -1);
         string what = (type < 0) ? (rising ? "support montant" : "support descendant") : (rising ? "résistance montante" : "résistance descendante");
         g_lnOk[slot] = (sig == g_dir) ? 1 : -1;
         g_lnPx[slot] = L.now;
         g_lnTxt[slot] = TFN[k] + " · " + what + " · " + IntegerToString(L.touches) + " contacts · " + TLStatus(L.status) + " · " + Num(L.now, _Digits);
         if(g_lnOk[slot] > 0)
            g_lnPro++;
         else
            g_lnCon++;
         TLDraw(nm, g_tf[k].r[L.i1].time, L.v1, g_tf[k].r[n - 1].time, L.now, g_lnOk[slot] > 0 ? InpTLPro : InpTLCon,
                k == 1 ? STYLE_SOLID : STYLE_DASH, (L.touches >= 3) ? (k == 1 ? 3 : 2) : (k == 1 ? 2 : 1), true);
         if(g_tlVisible)
            ObjectSetString(0, nm, OBJPROP_TOOLTIP, g_lnTxt[slot] + (g_lnOk[slot] > 0 ? " · pour notre idée" : " · contre notre idée"));
        }
     }
  }

//==================================================================
//  v1.50 · MES LIGNES : les trendlines que tu traces ou que tu ajustes
//  Elles comptent pour TES calculs (pour / contre, cassure), pas pour la conviction ni le backtest.
//==================================================================
void ShowToast(const string head, const string title, const string line, const color col, const color bg, const color bd);
#define MY_MAX 8
#define MPFX "FAAM_"
string   g_myTxt[MY_MAX];
int      g_myOk[MY_MAX];
int      g_myN = 0, g_myPro = 0, g_myCon = 0;
string   g_myAlerted[16];
int      g_myAlN = 0;

// v2.12 : TOUS les objets des outils ForexAverage commencent par « FA » (Analyste, zones, Pivots, Gate, Devises,
// Résumé…). Avant, les zones (FAAZ_), Résumé (FAR_), Devises (FAD_) et le Gate (FAG_) n'étaient pas reconnus :
// chacun de leurs objets créés ou effacés relançait tout le dessin de l'Analyste → MT5 saturé, voire planté.
// Seules les lignes que TU as ajustées (FAAM_) relancent le calcul de « Mes lignes ».
bool OurObject(const string nm)
  {
   return (StringFind(nm, "FA") == 0 && StringFind(nm, "FAAM_") != 0);
  }

double LineAt(const double p1, const int s1, const double p2, const int s2, const int s)
  {
   return p1 + (p2 - p1) * (double)(s1 - s) / (double)(s1 - s2);
  }

void BuildMyLines()
  {
   g_myN = 0;
   g_myPro = 0;
   g_myCon = 0;
   int tot = ObjectsTotal(0, 0, OBJ_TREND);
   for(int i = 0; i < tot && g_myN < MY_MAX; i++)
     {
      string nm = ObjectName(0, i, 0, OBJ_TREND);
      if(OurObject(nm))
         continue;
      if(StringGetCharacter(nm, 0) == '#' || StringFind(nm, "->") >= 0 || StringFind(nm, "autotrade") >= 0)
         continue;                                          // trait d'historique des trades MT5, pas une de tes lignes
      datetime t1 = (datetime)ObjectGetInteger(0, nm, OBJPROP_TIME, 0), t2 = (datetime)ObjectGetInteger(0, nm, OBJPROP_TIME, 1);
      double p1 = ObjectGetDouble(0, nm, OBJPROP_PRICE, 0), p2 = ObjectGetDouble(0, nm, OBJPROP_PRICE, 1);
      if(t2 < t1)
        {
         datetime tt = t1; t1 = t2; t2 = tt;
         double pq = p1; p1 = p2; p2 = pq;
        }
      int s1 = iBarShift(_Symbol, _Period, t1, false), s2 = iBarShift(_Symbol, _Period, t2, false);
      if(s1 <= s2 || s2 < 0 || p1 <= 0)
         continue;
      double v0 = LineAt(p1, s1, p2, s2, 0), v1 = LineAt(p1, s1, p2, s2, 1), v2 = LineAt(p1, s1, p2, s2, 2);
      double c1 = iClose(_Symbol, _Period, 1), c2 = iClose(_Symbol, _Period, 2);
      bool support = (iClose(_Symbol, _Period, s2) >= p2);     // tracée sous le prix = support, au-dessus = résistance
      bool rising = (p2 > p1);
      bool broken = support ? (c1 < v1) : (c1 > v1);
      bool justBroke = support ? (c1 < v1 && c2 >= v2) : (c1 > v1 && c2 <= v2);
      int sig = broken ? (support ? -1 : 1) : (rising ? 1 : -1);
      int k = g_myN++;
      g_myOk[k] = (sig == g_dir) ? 1 : -1;
      if(g_myOk[k] > 0)
         g_myPro++;
      else
         g_myCon++;
      string lab = (StringFind(nm, MPFX) == 0) ? "ligne ajustée" : nm;
      g_myTxt[k] = lab + " · " + string(support ? "support" : "résistance") + string(rising ? " montant" : " descendant")
                   + string(broken ? " cassé" : " tient") + " · " + Num(v0, _Digits);
      // cassure de ta ligne dans le sens du duel : alerte (une fois par ligne et par bougie)
      if(justBroke && sig == g_dir && InpTLAlert && InpAlertOn && g_duelReady)
        {
         string key = nm + "@" + IntegerToString((long)iTime(_Symbol, _Period, 1));
         bool seen = false;
         for(int q = 0; q < g_myAlN; q++)
            if(g_myAlerted[q] == key)
               seen = true;
         if(!seen)
           {
            for(int q = 15; q > 0; q--)
               g_myAlerted[q] = g_myAlerted[q - 1];
            g_myAlerted[0] = key;
            g_myAlN = MathMin(16, g_myAlN + 1);
            double pp = PipOf(_Symbol), entry = c1;
            int lo = iLowest(_Symbol, _Period, MODE_LOW, 20, 1), hi = iHighest(_Symbol, _Period, MODE_HIGH, 20, 1);
            double stop = (g_dir > 0) ? iLow(_Symbol, _Period, lo) - 2 * pp : iHigh(_Symbol, _Period, hi) + 2 * pp;
            double risk = g_dir * (entry - stop), tp = 0;
            double L[6];
            L[0] = g_lvR1[g_cp]; L[1] = g_lvS1[g_cp]; L[2] = g_lvR2[g_cp]; L[3] = g_lvS2[g_cp]; L[4] = g_lvP[g_cp]; L[5] = g_lvOuv[g_cp];
            for(int q = 0; q < 6; q++)
              {
               double dq = g_dir * (L[q] - entry);
               if(dq >= InpNextAtr * g_atr15[g_cp] && (tp == 0 || dq < g_dir * (tp - entry)))
                  tp = L[q];
              }
            double rr = (tp != 0 && risk > 0) ? g_dir * (tp - entry) / risk : 0;
            MqlDateTime b;
            TimeToStruct(ServerToBenin(TimeTradeServer()), b);
            string head = StringFormat("FOREXAVERAGE · ANALYSTE · %s · %02d:%02d", g_p[g_cp].name, b.hour, b.min);
            string msg = "Stop " + Num(stop, _Digits) + " (" + Num(risk / pp, 1) + " p) · TP " + (tp != 0 ? LvName(g_cp, tp) + " " + Num(tp, _Digits) : "aucun niveau")
                         + " · gain / risque 1:" + Num(rr, 1) + (RuleV("F3", 4) == 1 ? "" : " · duel non tenu");
            ShowToast(head, "CASSURE DE TA LIGNE · " + string(g_dir > 0 ? "ACHAT" : "VENTE"), msg, C_BULL, C_BULL_BG, C_BULL_BD);
            if(InpSoundChange != "")
               PlaySound(InpSoundChange);
            if(InpAlertPush)
               SendNotification("Analyste " + g_p[g_cp].name + " : cassure de ta ligne. " + msg);
           }
        }
     }
  }

//==================================================================
//  v1.80 · PLAN DE TRADE : stop de structure, TP dans le budget ADR, lot pour X % de risque
//  Observation seulement : l'Analyste ne passe aucun ordre.
//==================================================================
double NormLot(double lots)
  {
   double step = SymbolInfoDouble(_Symbol, SYMBOL_VOLUME_STEP), mn = SymbolInfoDouble(_Symbol, SYMBOL_VOLUME_MIN), mx = SymbolInfoDouble(_Symbol, SYMBOL_VOLUME_MAX);
   if(step > 0)
      lots = MathFloor(lots / step) * step;
   return MathMax(mn, MathMin(mx, lots));
  }

string Money(const double v) { return Num(v, 0) + " " + AccountInfoString(ACCOUNT_CURRENCY); }

void BuildPlan()
  {
   string nms[4] = {"plan_e","plan_sl","plan_tp1","plan_tp2"};
   g_plan1 = "";
   g_plan2 = "";
   g_plan3 = "";
   g_planCol = C_T2;
   if(!InpPlanShow || g_cp < 0 || !g_tf[2].ok)
     {
      for(int i = 0; i < 4; i++)
         ObjectDelete(0, LPFX + nms[i]);
      return;
     }
   int dg = _Digits;
   double pp = PipOf(_Symbol), a15 = g_atr15[g_cp];
   MqlTick tk;
   SymbolInfoTick(_Symbol, tk);
   double entry = (g_dir > 0) ? tk.ask : tk.bid;
   // stop : creux de la correction si la cassure de trendline est valide, sinon dernière structure M15
   double stop = 0;
   string sWhy = "";
   if(g_tlState == 5 && g_tlStop > 0 && g_dir * (entry - g_tlStop) > 0)
     {
      stop = g_tlStop;
      sWhy = "creux de la correction";
     }
   else if(g_guard[2] > 0 && g_dir * (entry - g_guard[2]) > 0)
     {
      stop = g_guard[2] - g_dir * InpStopBuffer * pp;
      sWhy = string(g_dir > 0 ? "dernier creux" : "dernier sommet") + " M15";
     }
   if(stop == 0 || g_dir * (entry - stop) < InpStopMinAtr * a15)
     {
      stop = entry - g_dir * InpStopMinAtr * a15;
      sWhy = (sWhy == "") ? Num(InpStopMinAtr, 1) + " ATR M15" : sWhy + ", élargi à " + Num(InpStopMinAtr, 1) + " ATR";
     }
   double risk = g_dir * (entry - stop);
   // budget ADR restant dans le sens du trade
   double dHi = iHigh(_Symbol, PERIOD_D1, 0), dLo = iLow(_Symbol, PERIOD_D1, 0);
   double budget = (g_adr[g_cp] > 0) ? g_adr[g_cp] - ((g_dir > 0) ? entry - dLo : dHi - entry) : 0;
   // niveaux devant le prix, du plus proche au plus loin
   double L[6], cand[6];
   L[0] = g_lvR1[g_cp]; L[1] = g_lvS1[g_cp]; L[2] = g_lvR2[g_cp]; L[3] = g_lvS2[g_cp]; L[4] = g_lvP[g_cp]; L[5] = g_lvOuv[g_cp];
   int nc = 0;
   for(int q = 0; q < 6; q++)
      if(g_dir * (L[q] - entry) >= InpNextAtr * a15)
         cand[nc++] = L[q];
   for(int i = 0; i < nc - 1; i++)
      for(int j = 0; j < nc - 1 - i; j++)
         if(g_dir * (cand[j] - entry) > g_dir * (cand[j + 1] - entry))
           {
            double t0 = cand[j]; cand[j] = cand[j + 1]; cand[j + 1] = t0;
           }
   double tp1 = 0, tp2 = 0;
   for(int i = 0; i < nc; i++)
     {
      double d = g_dir * (cand[i] - entry);
      if(d > budget)
         break;
      if(tp1 == 0)
         tp1 = cand[i];
      else if(tp2 == 0)
         tp2 = cand[i];
     }
   bool capped = false;
   if(tp1 == 0 && budget > 0)            // aucun niveau dans le budget : TP1 au bout du budget ADR
     {
      tp1 = entry + g_dir * budget;
      capped = true;
     }
   // lot pour le risque choisi
   double loss1 = 0, lot = 0, money = AccountInfoDouble(ACCOUNT_BALANCE) * InpRiskPct / 100.0;
   if(OrderCalcProfit(g_dir > 0 ? ORDER_TYPE_BUY : ORDER_TYPE_SELL, _Symbol, 1.0, entry, stop, loss1) && loss1 < 0)
      lot = NormLot(money / -loss1);
   double g1 = 0, g2 = 0;
   if(tp1 != 0 && !OrderCalcProfit(g_dir > 0 ? ORDER_TYPE_BUY : ORDER_TYPE_SELL, _Symbol, lot, entry, tp1, g1))
      g1 = 0;
   if(tp2 != 0 && !OrderCalcProfit(g_dir > 0 ? ORDER_TYPE_BUY : ORDER_TYPE_SELL, _Symbol, lot, entry, tp2, g2))
      g2 = 0;
   double rr1 = (tp1 != 0 && risk > 0) ? g_dir * (tp1 - entry) / risk : 0, rr2 = (tp2 != 0 && risk > 0) ? g_dir * (tp2 - entry) / risk : 0;
   string dirT = (g_dir > 0) ? "ACHAT" : "VENTE";
   g_plan1 = dirT + " ~" + Num(entry, dg) + " · stop " + Num(stop, dg) + " (" + Num(risk / pp, 1) + " p, " + sWhy + ") · lot " + Num(lot, 2)
             + " pour " + Num(InpRiskPct, 2) + " % (−" + Money(money) + ")";
   if(tp1 == 0)
     {
      g_plan2 = "Pas de TP : budget ADR épuisé (" + Num(budget / pp, 1) + " p restants).";
      g_plan3 = "Pas de place aujourd'hui dans ce sens : ne pas entrer.";
      g_planCol = C_BEAR;
     }
   else
     {
      g_plan2 = "TP1 " + (capped ? "fin du budget ADR " : LvName(g_cp, tp1) + " ") + Num(tp1, dg) + " (+" + Num(g_dir * (tp1 - entry) / pp, 1) + " p, 1:" + Num(rr1, 1)
                + ", +" + Money(g1 * InpTP1Part / 100.0) + " sur " + Num(InpTP1Part, 0) + " %)"
                + (tp2 != 0 ? " · TP2 " + LvName(g_cp, tp2) + " " + Num(tp2, dg) + " (+" + Num(g_dir * (tp2 - entry) / pp, 1) + " p, 1:" + Num(rr2, 1) + ")" : " · pas de TP2 dans le budget");
      g_plan3 = "Budget ADR restant " + Num(budget / pp, 1) + " p";
      if(rr1 < InpPlanMinRR)
        {
         g_plan3 += " · PAS DE PLACE : TP1 < " + Num(InpPlanMinRR, 1) + " × le risque.";
         g_planCol = C_BEAR;
        }
      else
        {
         g_plan3 += " · après le TP1 : stop au prix d'entrée sur le reste.";
         g_planCol = (g_vCode == 0 || g_tlValid) ? C_BULL : C_WARN;
        }
      if(!(g_vCode == 0 || g_tlValid))
         g_plan3 += " Plan indicatif : le verdict dit « " + g_vTitle + " ».";
     }
   // lignes sur le graphique (segments de 2 h à partir de maintenant)
   datetime t1 = iTime(_Symbol, PERIOD_M5, 0), t2 = t1 + 7200;
   TLDraw(LPFX + "plan_e", t1, entry, t2, entry, C_T3, STYLE_DOT, 1, false);
   TLDraw(LPFX + "plan_sl", t1, stop, t2, stop, clrTomato, STYLE_DASH, 1, false);
   if(tp1 != 0)
      TLDraw(LPFX + "plan_tp1", t1, tp1, t2, tp1, clrMediumSeaGreen, STYLE_DASH, 1, false);
   else
      ObjectDelete(0, LPFX + "plan_tp1");
   if(tp2 != 0)
      TLDraw(LPFX + "plan_tp2", t1, tp2, t2, tp2, clrMediumSeaGreen, STYLE_DOT, 1, false);
   else
      ObjectDelete(0, LPFX + "plan_tp2");
   if(g_tlVisible)
     {
      ObjectSetString(0, LPFX + "plan_sl", OBJPROP_TOOLTIP, "Plan · stop " + Num(stop, dg));
      if(tp1 != 0)
         ObjectSetString(0, LPFX + "plan_tp1", OBJPROP_TOOLTIP, "Plan · TP1 " + Num(tp1, dg));
      if(tp2 != 0)
         ObjectSetString(0, LPFX + "plan_tp2", OBJPROP_TOOLTIP, "Plan · TP2 " + Num(tp2, dg));
     }
  }


//==================================================================
//  v2.09 · ZONES D'ENTRÉE SUR LE GRAPHIQUE (demande de Bil, 30/11/2026)
//  Zones de PRIX seulement, sans condition de duel :
//   VERT  = autour des niveaux choisis (pivots par défaut), ± 0,3 ATR M15 : là où l'on peut entrer ;
//   ROUGE = entre ces niveaux, au-dessus et en dessous : on n'entre pas.
//  Couleurs pâles, derrière les bougies. Lecture seulement : aucun ordre.
//==================================================================
#define ZPFX "FAAZ_"
bool   g_zonesOn = true;
string ZLV[17] = {"P", "R1", "S1", "R2", "S2", "R3", "S3", "Ouv", "H veille", "B veille", "Ouv sem",
                  "PWH", "PWL", "PMH", "PML", "Ouv mois", "Clôt mois"};
string ZGV() { return "FAA_zn_" + IntegerToString((long)ChartID()); }

color ZMix(const color base, const color tint, const double k)
  {
   int br = (int)(base & 0xFF), bgc = (int)((base >> 8) & 0xFF), bb = (int)((base >> 16) & 0xFF);
   int tr = (int)(tint & 0xFF), tg = (int)((tint >> 8) & 0xFF), tb = (int)((tint >> 16) & 0xFF);
   int r = (int)MathRound(br + (tr - br) * k), g = (int)MathRound(bgc + (tg - bgc) * k), b = (int)MathRound(bb + (tb - bb) * k);
   return (color)(r | (g << 8) | (b << 16));
  }

void ZRect(const string id, const datetime t1, const double p1, const datetime t2, const double p2, const color c)
  {
   string n = ZPFX + id;
   if(ObjectFind(0, n) < 0)
     {
      ObjectCreate(0, n, OBJ_RECTANGLE, 0, t1, p1, t2, p2);
      ObjectSetInteger(0, n, OBJPROP_FILL, true);
      ObjectSetInteger(0, n, OBJPROP_BACK, true);          // derrière les bougies : le graphique reste lisible
      ObjectSetInteger(0, n, OBJPROP_SELECTABLE, false);
      ObjectSetInteger(0, n, OBJPROP_HIDDEN, true);
     }
   else
     {
      ObjectMove(0, n, 0, t1, p1);
      ObjectMove(0, n, 1, t2, p2);
     }
   ObjectSetInteger(0, n, OBJPROP_COLOR, c);
  }

void ZLine(const string id, const double p, const color c, const string tip)
  {
   string n = ZPFX + id;
   if(ObjectFind(0, n) < 0)
     {
      ObjectCreate(0, n, OBJ_HLINE, 0, 0, p);
      ObjectSetInteger(0, n, OBJPROP_STYLE, STYLE_DASH);
      ObjectSetInteger(0, n, OBJPROP_WIDTH, 1);
      ObjectSetInteger(0, n, OBJPROP_BACK, true);
      ObjectSetInteger(0, n, OBJPROP_SELECTABLE, false);
      ObjectSetInteger(0, n, OBJPROP_HIDDEN, true);
     }
   ObjectSetDouble(0, n, OBJPROP_PRICE, p);
   ObjectSetInteger(0, n, OBJPROP_COLOR, c);
   ObjectSetString(0, n, OBJPROP_TOOLTIP, tip);
  }

void ZText(const string id, const datetime t, const double p, const string txt, const color c)
  {
   string n = ZPFX + id;
   if(ObjectFind(0, n) < 0)
     {
      ObjectCreate(0, n, OBJ_TEXT, 0, t, p);
      ObjectSetInteger(0, n, OBJPROP_ANCHOR, ANCHOR_RIGHT_LOWER);
      ObjectSetInteger(0, n, OBJPROP_SELECTABLE, false);
      ObjectSetInteger(0, n, OBJPROP_HIDDEN, true);
      ObjectSetString(0, n, OBJPROP_FONT, FONT_TXT);
      ObjectSetInteger(0, n, OBJPROP_FONTSIZE, 8);
     }
   ObjectMove(0, n, 0, t, p);
   ObjectSetString(0, n, OBJPROP_TEXT, StringLen(txt) > 62 ? StringSubstr(txt, 0, 61) + "…" : txt);
   ObjectSetInteger(0, n, OBJPROP_COLOR, c);
  }

void ZClear() { ObjectsDeleteAll(0, ZPFX); }

void DecisionZones()
  {
   // v2.09 : zones de PRIX seulement (pas de duel) · vert autour des niveaux choisis, rouge entre eux
   if(!InpZones || !g_zonesOn)
     {
      ZClear();
      return;
     }
   // v2.18 : largeur FIGÉE pour la journée (ATR M15 moyen de la veille), sinon les zones bougeaient
   //         à chaque bougie M15 et se recréaient sans arrêt
   static datetime aDay = 0;
   static double   aFix = 0;
   datetime dNow = iTime(_Symbol, PERIOD_D1, 0);
   if(dNow != aDay || aFix <= 0)
     {
      MqlRates m15[];
      int nm = CopyRates(_Symbol, PERIOD_M15, dNow - 86400, dNow - 1, m15);
      double sum = 0;
      int cnt = 0;
      for(int i = 1; i < nm; i++)
        {
         sum += MathMax(m15[i].high - m15[i].low, MathMax(MathAbs(m15[i].high - m15[i - 1].close), MathAbs(m15[i].low - m15[i - 1].close)));
         cnt++;
        }
      if(cnt >= 20)
        {
         aFix = sum / cnt;
         aDay = dNow;
        }
      else
        {
         double hh = iHigh(_Symbol, PERIOD_D1, 1), ll = iLow(_Symbol, PERIOD_D1, 1);
         if(hh > ll)
           {
            aFix = (hh - ll) / 20.0;                          // repli : historique M15 pas encore chargé
            aDay = 0;                                         // on réessaiera au prochain passage
           }
        }
     }
   double a = aFix;
   FALSet fs;
   FAL_Get(_Symbol, fs);
   if(!fs.dayOk || a <= 0)
      return;                       // v2.18 : données momentanément absentes : on garde les zones affichées (pas d'effacement)
   double L[17];
   string N[17];
   bool use[17];
   L[0] = fs.P; L[1] = fs.R1; L[2] = fs.S1; L[3] = fs.R2; L[4] = fs.S2; L[5] = fs.R3; L[6] = fs.S3;
   L[7] = fs.Ouv; L[8] = fs.HV; L[9] = fs.BV; L[10] = fs.OuvSem;
   L[11] = fs.PWH; L[12] = fs.PWL; L[13] = fs.PMH; L[14] = fs.PML; L[15] = fs.OuvMois; L[16] = fs.PMC;
   for(int q = 0; q < 17; q++)
     {
      N[q] = ZLV[q];
      use[q] = (q <= 6) ? InpZPivots : (q == 8 || q == 9) ? InpZVeille : (q == 7) ? InpZOuvJour : (q == 10) ? InpZOuvSem
               : (q == 15) ? InpZOuvMois : (q == 11 || q == 12) ? InpZWeek : InpZMonth;
     }
   // bandes vertes, triées du bas vers le haut, fusionnées si elles se touchent
   double lo[], hi[];
   string nm[];
   int nb = 0;
   double v[];
   string vn[];
   int nv = 0;
   for(int q = 0; q < 17; q++)
     {
      if(!use[q] || !FAL_Valid(L[q]))
         continue;
      ArrayResize(v, nv + 1);
      ArrayResize(vn, nv + 1);
      v[nv] = L[q];
      vn[nv] = N[q];
      nv++;
     }
   for(int x = 0; x < nv; x++)
      for(int y = x + 1; y < nv; y++)
         if(v[y] < v[x])
           {
            double tv = v[x];
            v[x] = v[y];
            v[y] = tv;
            string tn = vn[x];
            vn[x] = vn[y];
            vn[y] = tn;
           }
   double hw = InpZoneHalf * a;
   for(int x = 0; x < nv; x++)
     {
      if(nb > 0 && v[x] - hw <= hi[nb - 1])
        {
         hi[nb - 1] = v[x] + hw;
         nm[nb - 1] += " · " + vn[x];
         continue;
        }
      ArrayResize(lo, nb + 1);
      ArrayResize(hi, nb + 1);
      ArrayResize(nm, nb + 1);
      lo[nb] = v[x] - hw;
      hi[nb] = v[x] + hw;
      nm[nb] = vn[x];
      nb++;
     }
   if(nb == 0)
     {
      ZClear();
      return;
     }
   color bg = (color)ChartGetInteger(0, CHART_COLOR_BACKGROUND);
   double k = MathMax(0.05, MathMin(0.6, InpZoneTint / 100.0));
   color cG = ZMix(bg, C'0x2E,0xB8,0x6A', k), cR = ZMix(bg, C'0xE0,0x45,0x4C', k * 0.75);
   color cGt = ZMix(bg, C'0x4C,0xC3,0x8A', 0.85);
   datetime t1 = iTime(_Symbol, PERIOD_D1, 0);
   if(t1 <= 0)
      t1 = TimeCurrent() - 86400;
   datetime t2 = t1 + 86400 + 2 * 3600, tl = t1 + 86400;      // v2.18 : bords fixes pour toute la journée
   // v2.12 : étendue fixe (ne dépend plus du zoom du graphique, sinon tout était redessiné sans arrêt)
   double top = hi[nb - 1] + 60 * a, bot = lo[0] - 60 * a;
   // rien n'a changé : on ne touche à rien (graphique fluide)
   static string lastSig = "";
   string sig = IntegerToString((long)t1) + "|" + IntegerToString(nb) + "|" + DoubleToString(lo[0], _Digits) + "|" + DoubleToString(hi[nb - 1], _Digits)
                + "|" + DoubleToString(top, _Digits) + "|" + DoubleToString(bot, _Digits) + "|" + IntegerToString(cG) + "|" + IntegerToString(cR)
                + "|" + IntegerToString((long)t2);
   for(int b = 0; b < nb; b++)
      sig += "|" + DoubleToString(lo[b], _Digits);
   if(sig == lastSig && ObjectFind(0, ZPFX + "g0") >= 0)
      return;
   lastSig = sig;
   static int lastNb = 0;
   for(int b = nb; b < lastNb; b++)                       // v2.18 : on retire seulement les zones en trop
     {
      ObjectDelete(0, ZPFX + "g" + IntegerToString(b));
      ObjectDelete(0, ZPFX + "t" + IntegerToString(b));
      ObjectDelete(0, ZPFX + "r" + IntegerToString(b));
     }
   if(nb > 0)
      ObjectDelete(0, ZPFX + "r" + IntegerToString(nb - 1));
   lastNb = nb;
   ZRect("rb", t1, bot, t2, lo[0], cR);                                       // sous la zone la plus basse
   for(int b = 0; b < nb; b++)
     {
      ZRect("g" + IntegerToString(b), t1, lo[b], t2, hi[b], cG);              // zone où l'on peut entrer
      ZText("t" + IntegerToString(b), tl, hi[b], nm[b], cGt);
      if(b + 1 < nb)
         ZRect("r" + IntegerToString(b), t1, hi[b], t2, lo[b + 1], cR);       // entre deux zones : on n'entre pas
     }
   ZRect("rt", t1, hi[nb - 1], t2, top, cR);                                  // au-dessus de la zone la plus haute
  }

//==================================================================
//  v1.90 · ZONE DE CORRECTION PROBABLE
//  Plus le momentum s'essouffle (phases) et plus il y a de divergences, plus la correction
//  attendue est profonde (Fibonacci de l'impulsion du jour). La zone est ensuite calée sur
//  les niveaux qui s'y trouvent (pivots, MM50, structure, trendlines).
//==================================================================
void ZoneDraw(const string n, const datetime t1, const double p1, const datetime t2, const double p2, const color c)
  {
   if(!g_tlVisible)
     {
      ObjectDelete(0, n);
      return;
     }
   if(ObjectFind(0, n) < 0)
      ObjectCreate(0, n, OBJ_RECTANGLE, 0, t1, p1, t2, p2);
   else
     {
      ObjectMove(0, n, 0, t1, p1);
      ObjectMove(0, n, 1, t2, p2);
     }
   ObjectSetInteger(0, n, OBJPROP_COLOR, c);
   ObjectSetInteger(0, n, OBJPROP_FILL, true);
   ObjectSetInteger(0, n, OBJPROP_BACK, true);
   ObjectSetInteger(0, n, OBJPROP_SELECTABLE, false);
   ObjectSetInteger(0, n, OBJPROP_HIDDEN, true);
  }

void BuildZone()
  {
   g_zone1 = "";
   g_zone2 = "";
   g_zone3 = "";
   g_zoneCol = C_T2;
   if(!InpZoneShow || g_cp < 0 || !g_tf[2].ok || !g_tf[1].ok)
     {
      ObjectDelete(0, LPFX + "zone");
      ObjectDelete(0, LPFX + "zinv");
      return;
     }
   int dg = _Digits;
   double pp = PipOf(_Symbol), a15 = g_atr15[g_cp];
   MqlTick tk;
   SymbolInfoTick(_Symbol, tk);
   double px = tk.bid;
   // impulsion du jour dans le sens du duel
   double dHi = iHigh(_Symbol, PERIOD_D1, 0), dLo = iLow(_Symbol, PERIOD_D1, 0);
   double ext = (g_dir > 0) ? dHi : dLo, base = (g_dir > 0) ? dLo : dHi, imp = g_dir * (ext - base);
   if(imp < InpImpulseAtr * a15)
     {
      ObjectDelete(0, LPFX + "zone");
      ObjectDelete(0, LPFX + "zinv");
      g_zone1 = "Pas d'impulsion nette aujourd'hui (" + Num(imp / pp, 1) + " p) : pas de correction à prévoir.";
      return;
     }
   // état du momentum et divergences
   int sc = 0;
   string why = "";
   string phs = "H1 " + PHN[g_phase[1]] + " · M15 " + PHN[g_phase[2]] + " · M5 " + PHN[g_phase[3]];
   if(g_phase[1] == 2) sc += 1;
   if(g_phase[1] == 3) sc += 2;
   if(g_phase[2] == 2) sc += 1;
   if(g_phase[2] == 3) sc += 2;
   string dv = "";
   if(RuleV("M4", 2) == 0) { sc += 1; dv += "M15"; }
   if(RuleV("M4", 1) == 0) { sc += 2; dv += (dv == "" ? "" : ", ") + string("H1"); }
   if(RuleV("M4", 0) == 0) { sc += 1; dv += (dv == "" ? "" : ", ") + string("H4"); }
   double used = (g_adr[g_cp] > 0) ? (dHi - dLo) / g_adr[g_cp] * 100.0 : 0;
   if(used > 100) sc += 1;
   double f1, f2;
   string depth;
   if(sc == 0)      { f1 = 0.236; f2 = 0.382; depth = "correction légère (23,6–38,2 %)"; g_zoneCol = C_BULL; }
   else if(sc <= 2) { f1 = 0.382; f2 = 0.500; depth = "correction normale (38,2–50 %)"; g_zoneCol = C_WARN; }
   else if(sc <= 4) { f1 = 0.500; f2 = 0.618; depth = "correction profonde (50–61,8 %)"; g_zoneCol = C_WARN; }
   else             { f1 = 0.618; f2 = 0.786; depth = "correction très profonde (61,8–78,6 %), retournement possible"; g_zoneCol = C_BEAR; }
   double zA = ext - g_dir * f1 * imp, zB = ext - g_dir * f2 * imp;     // zA : bord proche, zB : bord lointain
   double zHi = MathMax(zA, zB), zLo = MathMin(zA, zB), tol = InpZoneConfAtr * a15;
   // confluences : niveaux qui tombent dans la zone (± tolérance)
   string names[12];
   double vals[12];
   int n = 0;
   names[n] = "P"; vals[n++] = g_lvP[g_cp];
   names[n] = "Ouv"; vals[n++] = g_lvOuv[g_cp];
   names[n] = "R1"; vals[n++] = g_lvR1[g_cp];
   names[n] = "S1"; vals[n++] = g_lvS1[g_cp];
   names[n] = "R2"; vals[n++] = g_lvR2[g_cp];
   names[n] = "S2"; vals[n++] = g_lvS2[g_cp];
   names[n] = "MM50 M15"; vals[n++] = g_tf[2].ema[g_tf[2].n - 2];
   names[n] = "MM50 H1"; vals[n++] = g_tf[1].ema[g_tf[1].n - 2];
   if(g_guard[2] > 0) { names[n] = "structure M15"; vals[n++] = g_guard[2]; }
   if(g_guard[1] > 0) { names[n] = "structure H1"; vals[n++] = g_guard[1]; }
   int sup = (g_dir > 0) ? 0 : 1;                // trendline des creux (achat) ou des sommets (vente)
   for(int t = 0; t < 2 && n < 12; t++)
      if(g_lnOk[t * 2 + sup] != 0 && g_lnPx[t * 2 + sup] > 0)
        {
         names[n] = string(t == 0 ? "trendline H1" : "trendline M15");
         vals[n++] = g_lnPx[t * 2 + sup];
        }
   string conf = "";
   int nconf = 0;
   double sumc = 0;
   for(int i = 0; i < n; i++)
      if(vals[i] >= zLo - tol && vals[i] <= zHi + tol)
        {
         conf += (conf == "" ? "" : ", ") + names[i] + " " + Num(vals[i], dg);
         nconf++;
         sumc += vals[i];
        }
   double key = (nconf > 0) ? sumc / nconf : (zA + zB) / 2.0;
   // invalidation : au-delà de 78,6 % ou du départ de l'impulsion, ce n'est plus une correction
   double inv = ext - g_dir * 0.786 * imp;
   double now = g_dir * (ext - px) / imp * 100.0;
   g_zone1 = "Momentum : " + phs + (dv != "" ? " · divergence classique " + dv : " · pas de divergence") + " → " + depth + ".";
   g_zone2 = "Zone " + Num(zA, dg) + " – " + Num(zB, dg) + (nconf > 0 ? " · confluences : " + conf + " · point clé ≈ " + Num(key, dg) : " · aucune confluence : zone moins fiable");
   g_zone3 = "Prix actuel : repli de " + Num(MathMax(0, now), 0) + " % de l'impulsion. Retournement si clôture M15 au-delà de " + Num(inv, dg)
             + " (78,6 %), puis du départ " + Num(base, dg) + ".";
   datetime t1 = iTime(_Symbol, PERIOD_M5, 0), t2 = t1 + 3 * 3600;
   ZoneDraw(LPFX + "zone", t1, zHi, t2, zLo, InpZoneColor);
   TLDraw(LPFX + "zinv", t1, inv, t2, inv, clrTomato, STYLE_DOT, 1, false);
   if(g_tlVisible)
     {
      ObjectSetString(0, LPFX + "zone", OBJPROP_TOOLTIP, "Zone de correction probable · " + depth);
      ObjectSetString(0, LPFX + "zinv", OBJPROP_TOOLTIP, "Au-delà : retournement plutôt que correction");
     }
  }

//==================================================================
//  v1.91 · TENUE DU NIVEAU — mêmes calculs que le Gate v1.24
//  Test 12 mois (28 paires, ~3 100 retours sur niveau dans le sens du duel) :
//  tient 48 % sans rien · 55 % 1 confluence · 57 % divergence du repli · 60 % les deux ·
//  65 % 2 confluences ou plus. Vitesse du repli et histogramme qui faiblit : aucun pouvoir.
//==================================================================
// v2.05 (29/11/2026) : nouveau test 12 mois contre des niveaux FACTICES (milieux entre pivots) :
//   famille isolée ou non, rejets des sœurs : aucun écart stable avec un niveau factice (≈ 45-48 %).
//   Seule la confluence de 2 vrais niveaux revient dans les deux moitiés de l'année (+8 à +12 points, petit échantillon).
//   Les « % de tenir » sont donc retirés de l'affichage : ces lignes restent une LECTURE, pas une probabilité.
//   Limite : test sur clôtures M5 (sans mèches) — à revérifier avec l'export OHLC.
int TnLevels(const string sym, double &L[], string &N[])
  {
   MqlRates d[];
   int nd = CopyRates(sym, PERIOD_D1, 0, 10, d);
   if(nd < 3)
      return 0;
   int y = -1;
   for(int i = nd - 2; i >= 0; i--)
     {
      MqlDateTime t;
      TimeToStruct(d[i].time, t);
      if(t.day_of_week != 0 && t.day_of_week != 6)
        {
         y = i;
         break;
        }
     }
   if(y < 0)
      return 0;
   double H = d[y].high, B = d[y].low, C = d[y].close, P = (H + B + C) / 3.0;
   ArrayResize(L, 11);
   ArrayResize(N, 11);
   L[0] = P;               N[0] = "P";
   L[1] = 2 * P - B;       N[1] = "R1";
   L[2] = 2 * P - H;       N[2] = "S1";
   L[3] = P + (H - B);     N[3] = "R2";
   L[4] = P - (H - B);     N[4] = "S2";
   L[5] = H + 2 * (P - B); N[5] = "R3";
   L[6] = B - 2 * (H - P); N[6] = "S3";
   L[7] = d[nd - 1].open;  N[7] = "Ouv";
   L[8] = H;               N[8] = "H veille";
   L[9] = B;               N[9] = "B veille";
   MqlRates w[];
   if(CopyRates(sym, PERIOD_W1, 0, 1, w) == 1)
     {
      L[10] = w[0].open;
      N[10] = "Ouv sem";
      return 11;
     }
   return 10;
  }

double TnEma(const string sym, const ENUM_TIMEFRAMES tf, const int per)
  {
   double c[];
   int n = CopyClose(sym, tf, 0, per * 6, c);
   if(n < per * 2)
      return 0;
   double k = 2.0 / (per + 1.0), e = c[0];
   for(int i = 1; i < n; i++)
      e = c[i] * k + e * (1.0 - k);
   return e;
  }

// Divergence du repli en M5 depuis l'ouverture du jour : le repli fait un nouvel extrême
// mais la ligne MACD (12,26) reste au-dessus (achat) / au-dessous (vente) de son extrême du repli.
bool TnDiv(const string sym, const int side)
  {
   MqlRates d[];
   if(CopyRates(sym, PERIOD_D1, 0, 1, d) != 1)
      return false;
   double c[];
   datetime tm[];
   int n = CopyClose(sym, PERIOD_M5, 0, 400, c);
   if(n < 120 || CopyTime(sym, PERIOD_M5, 0, 400, tm) != n)
      return false;
   double m[];
   ArrayResize(m, n);
   double k1 = 2.0 / 13.0, k2 = 2.0 / 27.0, e1 = c[0], e2 = c[0];
   for(int i = 0; i < n; i++)
     {
      e1 = c[i] * k1 + e1 * (1 - k1);
      e2 = c[i] * k2 + e2 * (1 - k2);
      m[i] = e2 == 0 ? 0 : e1 - e2;
     }
   int s0 = n - 1;
   while(s0 > 0 && tm[s0 - 1] >= d[0].time)
      s0--;
   if(n - s0 < 10)
      return false;
   int pk = s0;
   for(int i = s0; i < n; i++)
      if(side * c[i] > side * c[pk])
         pk = i;
   if(n - 1 - pk < 8)
      return false;
   double pMin = side * c[pk], mMin = side * m[pk];
   for(int i = pk; i < n - 1; i++)
     {
      pMin = MathMin(pMin, side * c[i]);
      mMin = MathMin(mMin, side * m[i]);
     }
   return (side * c[n - 1] <= pMin && side * m[n - 1] > mMin);
  }

int TnConf(const double lv, const int self, const double &L[], const string &N[], const int n,
              const double e15, const double eh1, const double tol, string &txt)
  {
   int k = 0;
   txt = "";
   for(int i = 0; i < n; i++)
      if(i != self && MathAbs(L[i] - lv) <= tol)
        {
         k++;
         txt += (txt == "" ? "" : " + ") + N[i];
        }
   if(e15 > 0 && MathAbs(e15 - lv) <= tol)
     {
      k++;
      txt += (txt == "" ? "" : " + ") + "MM50 M15";
     }
   if(eh1 > 0 && MathAbs(eh1 - lv) <= tol)
     {
      k++;
      txt += (txt == "" ? "" : " + ") + "MM50 H1";
     }
   return k;
  }

int TnChance(const int conf, const bool div)
  {
   if(conf >= 2)
      return 65;
   if(conf == 1 && div)
      return 60;
   if(div)
      return 57;
   if(conf == 1)
      return 55;
   return 48;
  }

// famille : parmi les 12 paires sœurs (forte contre les autres, autres contre la faible),
// combien reculent elles aussi de plus de 0,5 ATR M15 sur la dernière heure ?
int TnFamily(int &nTot)
  {
   int back = 0;
   nTot = 0;
   for(int o = 0; o < 8; o++)
     {
      if(o == g_strong || o == g_weak)
         continue;
      for(int k = 0; k < 2; k++)
        {
         int a = (k == 0) ? g_strong : o, b = (k == 0) ? o : g_weak;
         int i = g_pi[a][b];
         if(i < 0 || !g_p[i].exists || g_atr15[i] <= 0)
            continue;
         int n = g_m5n[i];
         if(n < InpFamilyBars + 3)
            continue;
         double mv = (g_pb[i].r[n - 2].close - g_pb[i].r[n - 2 - InpFamilyBars].close) / g_atr15[i] * ((g_p[i].b == a) ? 1 : -1);
         nTot++;
         if(mv < -0.5)
            back++;
        }
     }
   return back;
  }

void BuildTenue()
  {
   g_tnOk = false;
   for(int k = 0; k < 7; k++)
      g_ten[k] = "";
   g_tenueCol = C_T2;
   if(!InpTenueShow || g_cp < 0 || g_dir == 0 || g_strong < 0 || g_weak < 0)
      return;
   double L[];
   string N[];
   int n = TnLevels(_Symbol, L, N);
   double a = g_atr15[g_cp];
   MqlTick t;
   if(n == 0 || a <= 0 || !SymbolInfoTick(_Symbol, t))
      return;
   int side = g_dir, dg = _Digits;
   double price = (side > 0) ? t.bid : t.ask, pp = PipOf(_Symbol);
   int best = -1;
   for(int i = 0; i < n; i++)
     {
      double dd = side * (price - L[i]);
      if(dd < -0.1 * a)
         continue;
      if(best < 0 || dd < side * (price - L[best]))
         best = i;
     }
   if(best < 0)
     {
      g_ten[0] = "Aucun niveau clé derrière le prix.";
      return;
     }
   double e15 = TnEma(_Symbol, PERIOD_M15, 50), eh1 = TnEma(_Symbol, PERIOD_H1, 50);
   string ctx = "";
   int conf = TnConf(L[best], best, L, N, n, e15, eh1, InpZoneConfAtr * a, ctx);
   bool dv = TnDiv(_Symbol, side);
   int famN = 0, fam = TnFamily(famN);
   bool iso = (famN == 0 || fam * 12 <= 5 * famN);
   double dist = side * (price - L[best]);
   string ok = "+", ko = "×";
   g_ten[0] = "Prochain niveau : " + N[best] + " " + Num(L[best], dg) + (dist <= 0.3 * a ? "  ·  LE PRIX EST DESSUS" : "  ·  à " + Num(dist / pp, 1) + " p");
   g_ten[1] = (conf > 0 ? ok : ko) + "  Niveau : " + (conf > 0 ? IntegerToString(conf) + " confluence" + (conf > 1 ? "s" : "") + " (" + ctx + ")" : "seul, aucune confluence");
   g_ten[2] = (dv ? ok : ko) + "  Repli : " + (dv ? "divergence, le repli s'essouffle" : "pas de divergence");
   g_ten[3] = (iso ? ok : ko) + "  Famille : " + IntegerToString(fam) + "/" + IntegerToString(famN) + " sœurs reculent aussi " + (iso ? "(repli de la paire seule)" : "(toute la famille recule)");
   bool has = (conf > 0 || dv);
   g_tnOk = true;
   g_tnHas = has;
   g_tnIso = iso;
   g_tnLvl = N[best];
   g_tnChance = (has && iso) ? (conf >= 2 ? 65 : 60) : (has ? 54 : 48);
   if(has && iso)
     {
      g_ten[4] = "→ Lecture : niveau soutenu (confluence ou divergence, paire seule à reculer)";
      g_ten[5] = "Attendre la reprise : cassure M3 dans le sens du duel, puis entrer.";
      g_tenueCol = C_BULL;
     }
   else if(has)
     {
      g_ten[4] = "→ Lecture : niveau soutenu, mais toute la famille recule";
      g_ten[5] = "Prudence : entrer seulement si la reprise M3 est nette, lot réduit.";
      g_tenueCol = C_WARN;
     }
   else
     {
      g_ten[4] = "→ Lecture : rien ne soutient ce niveau";
      g_ten[5] = "Regarder seulement. Le niveau suivant sera peut-être meilleur.";
      g_tenueCol = C_BEAR;
     }
   g_ten[6] = "Le niveau a cédé si clôture M15 au-delà de " + Num(L[best] - side * 0.6 * a, dg) + ".";
   if(g_grPct >= 0)                        // v1.95 : le verdict vient des autres paires des deux devises
     {
      int h = g_cgH[0] + g_cgH[1], bk = g_cgB[0] + g_cgB[1];
      g_ten[4] = "→ Lecture : " + IntegerToString(h) + " paire" + (h > 1 ? "s" : "") + " de " + CCY[g_p[g_cp].b] + "/" + CCY[g_p[g_cp].q]
                 + " ont tenu, " + IntegerToString(bk) + " ont cédé sur leur niveau";
      if(g_grPct >= 60)
        {
         g_ten[5] = "Les autres paires ont tenu : attendre la reprise M3 sur ce niveau, puis entrer.";
         g_tenueCol = C_BULL;
        }
      else if(g_grPct <= 40)
        {
         g_ten[5] = "Les autres paires ont cédé : ce niveau risque de céder aussi. Regarder seulement.";
         g_tenueCol = C_BEAR;
        }
      else
        {
         g_ten[5] = "Le groupe est partagé : attendre de voir comment ce niveau réagit.";
         g_tenueCol = C_WARN;
        }
     }
   else if(InpGroupShow)
     {
      g_ten[4] = "→ Aucune paire de " + CCY[g_p[g_cp].b] + " ni de " + CCY[g_p[g_cp].q] + " n'a encore réagi sur son niveau";
      g_ten[5] = "Attendre la première réaction : elle donnera le sens pour ce niveau.";
      g_tenueCol = C_T2;
     }
  }

//==================================================================
//  v1.94 · RÈGLE DU GROUPE (règle de Bil)
//  Le groupe = toutes les paires qui contiennent l'une des deux devises de la paire du graphique.
//  Chaque paire du groupe est lue sur SES niveaux clés (P, R/S, Ouv, H/B veille, Ouv sem), dans le
//  sens que la devise commune doit prendre. Pendant la correction, la première paire qui réagit
//  sur son niveau donne le sens : si elle ne tient pas, les autres ne tiendront pas ; si elle tient,
//  les autres devraient tenir.
//==================================================================
void GrpRead(const int i, const int dir, GrpRow &R)
  {
   R.p = i;
   R.dir = dir;
   R.st = -1;
   R.lvl = "";
   R.lv = 0;
   R.t = 0;
   R.dist = 0;
   R.age = 0;
   int n = g_m5n[i];
   double a = g_atr15[i];
   if(n < 30 || a <= 0)
      return;
   double L[];
   string N[];
   int nl = TnLevels(g_p[i].sym, L, N);
   if(nl == 0)
      return;
   datetime d0 = iTime(g_p[i].sym, PERIOD_D1, 0);
   int s0 = n - 1;
   while(s0 > 0 && g_pb[i].r[s0 - 1].time >= d0)
      s0--;
   int last = n - 2;                       // dernière bougie clôturée
   int evK = -1, evL = -1, evRes = 0, evM = -1;
   int lastTouch[];
   ArrayResize(lastTouch, nl);
   ArrayInitialize(lastTouch, -999);
   for(int k = s0 + 1; k <= last; k++)
     {
      double ck = g_pb[i].r[k].close;
      for(int q = 0; q < nl; q++)
        {
         double dd = dir * (ck - L[q]);
         if(dd < -0.1 * a || dd > InpGrpArriveAtr * a || k - lastTouch[q] < 12)
            continue;
         double mx = -1e9;
         for(int m = MathMax(s0, k - 12); m < k; m++)
            mx = MathMax(mx, dir * (g_pb[i].r[m].close - L[q]));
         if(mx < InpGrpAwayAtr * a)
            continue;
         lastTouch[q] = k;
         int res = 0, rm = -1;
         for(int m = k + 1; m <= last; m++)
           {
            double v = dir * (g_pb[i].r[m].close - L[q]) / a;
            if(v >= InpGrpHoldAtr)
              {
               res = 2;
               rm = m;
               break;
              }
            if(v <= -InpGrpBreakAtr)
              {
               res = 3;
               rm = m;
               break;
              }
           }
         evK = k;
         evL = q;
         evRes = res;
         evM = rm;
        }
     }
   if(evK >= 0 && (evRes == 0 || last - evM <= InpGrpWindow))
     {
      R.lvl = N[evL];
      R.lv = L[evL];
      R.st = (evRes == 0) ? 1 : evRes;
      R.t = g_pb[i].r[evRes == 0 ? evK : evM].time;
      R.age = last - (evRes == 0 ? evK : evM);
      return;
     }
   // pas de réaction récente : prochain niveau derrière le prix
   double px = g_pb[i].r[n - 1].close;
   int best = -1;
   for(int q = 0; q < nl; q++)
     {
      double dd = dir * (px - L[q]);
      if(dd < -0.1 * a)
         continue;
      if(best < 0 || dd < dir * (px - L[best]))
         best = q;
     }
   if(best < 0)
      return;
   R.lvl = N[best];
   R.lv = L[best];
   R.dist = dir * (px - L[best]) / a;
   R.st = (R.dist <= InpGrpArriveAtr) ? 1 : 0;
   R.t = g_pb[i].r[n - 1].time;
  }

// Une devise = ses 7 paires, chacune lue sur ses propres niveaux, dans le sens que la devise doit prendre.
// Statistique du moment : parmi les paires de la devise qui ont réagi sur leur niveau dans la fenêtre
// (2 h par défaut), combien ont tenu / cédé. La première qui a réagi est mise en avant (règle de Bil).
void BuildCcy(const int c, const int sgn, const int slot)
  {
   g_cgN[slot] = 0;
   g_cgH[slot] = 0;
   g_cgB[slot] = 0;
   g_cgOn[slot] = 0;
   g_cgFirst[slot] = -1;
   g_cgCcy[slot] = c;
   g_cgSgn[slot] = sgn;
   GrpRow tmp[];
   ArrayResize(tmp, 0);
   for(int i = 0; i < 28; i++)
     {
      if(!g_p[i].exists || (g_p[i].b != c && g_p[i].q != c))
         continue;
      int dir = (g_p[i].b == c) ? sgn : -sgn;
      GrpRow R;
      GrpRead(i, dir, R);
      if(R.st < 0)
         continue;
      int k = ArraySize(tmp);
      ArrayResize(tmp, k + 1);
      tmp[k] = R;
     }
   int n = ArraySize(tmp);
   for(int x = 0; x < n; x++)
      for(int y = x + 1; y < n; y++)
        {
         int rx = (tmp[x].st >= 2) ? 0 : (tmp[x].st == 1 ? 1 : 2), ry = (tmp[y].st >= 2) ? 0 : (tmp[y].st == 1 ? 1 : 2);
         bool sw = (ry < rx) || (ry == rx && rx == 0 && tmp[y].t < tmp[x].t) || (ry == rx && rx == 2 && tmp[y].dist < tmp[x].dist);
         if(sw)
           {
            GrpRow z = tmp[x];
            tmp[x] = tmp[y];
            tmp[y] = z;
           }
        }
   n = MathMin(n, 7);
   g_cgN[slot] = n;
   for(int x = 0; x < n; x++)
     {
      g_cg[slot][x] = tmp[x];
      if(tmp[x].p == g_cp)
         continue;                         // la paire du graphique ne compte pas dans sa propre statistique
      if(tmp[x].st == 2)
         g_cgH[slot]++;
      if(tmp[x].st == 3)
         g_cgB[slot]++;
      if(tmp[x].st == 1)
         g_cgOn[slot]++;
      if(tmp[x].st >= 2 && g_cgFirst[slot] < 0)
         g_cgFirst[slot] = x;
     }
  }

void BuildGroup()
  {
   g_grRule = "";
   g_grHead = "";
   g_grCol = C_T2;
   g_grPct = -1;
   g_cgN[0] = 0;
   g_cgN[1] = 0;
   if(!InpGroupShow || g_cp < 0 || g_dir == 0)
      return;
   int cb = g_p[g_cp].b, cq = g_p[g_cp].q;
   BuildCcy(cb, g_dir, 0);
   BuildCcy(cq, -g_dir, 1);
   int h = g_cgH[0] + g_cgH[1], b = g_cgB[0] + g_cgB[1];
   if(h + b == 0)
     {
      g_grRule = "Aucune paire de " + CCY[cb] + " ni de " + CCY[cq] + " n'a encore réagi sur son niveau : attendre la première.";
      return;
     }
   g_grPct = (int)MathRound(100.0 * (h + 1) / (h + b + 2));
   // la première réaction, toutes devises confondues
   int fs = -1, fx = -1;
   for(int sl = 0; sl < 2; sl++)
     {
      int x = g_cgFirst[sl];
      if(x < 0)
         continue;
      if(fs < 0 || g_cg[sl][x].t < g_cg[fs][fx].t)
        {
         fs = sl;
         fx = x;
        }
     }
   string fn = g_p[g_cg[fs][fx].p].name + (g_cg[fs][fx].st == 2 ? " a TENU " : " a CÉDÉ ") + g_cg[fs][fx].lvl;
   g_grRule = IntegerToString(h + b) + " niveau" + (h + b > 1 ? "x" : "") + " testé" + (h + b > 1 ? "s" : "") + " depuis " + IntegerToString(InpGrpWindow * 5 / 60) + " h : "
              + IntegerToString(h) + " tenu" + (h > 1 ? "s" : "") + ", " + IntegerToString(b) + " cédé" + (b > 1 ? "s" : "") + " (lecture pour " + g_p[g_cp].name
              + "). Première réaction : " + fn + ".";
   g_grCol = (g_grPct >= 60) ? C_BULL : (g_grPct <= 40 ? C_BEAR : C_WARN);
  }

int DrawGroup(int y)
  {
   if(!InpGroupShow || (g_cgN[0] == 0 && g_cgN[1] == 0))
      return y;
   y = SectionTitle("grt", y, "LES PAIRES DE CHAQUE DEVISE SUR LEURS NIVEAUX", "fenêtre " + IntegerToString(InpGrpWindow * 5 / 60) + " h");
   int row = 0;
   for(int sl = 0; sl < 2; sl++)
     {
      int c = g_cgCcy[sl];
      string hd = CCY[c] + (g_cgSgn[sl] > 0 ? " fort" : " faible") + "  ·  " + IntegerToString(g_cgH[sl]) + " tenu · " + IntegerToString(g_cgB[sl]) + " cédé · "
                  + IntegerToString(g_cgOn[sl]) + " sur le niveau";
      Text("grh" + IntegerToString(sl), XL, y, hd, g_cgSgn[sl] > 0 ? C_BULL : C_BEAR, FONT_BOLD, 8);
      y += 16;
      int shown = 0, hidden = 0;
      for(int x = 0; x < g_cgN[sl]; x++)
        {
         GrpRow r = g_cg[sl][x];
         if(r.st == 0 && r.dist > 1.5 && r.p != g_cp)
           {
            hidden++;
            continue;
           }
         int dg = (int)SymbolInfoInteger(g_p[r.p].sym, SYMBOL_DIGITS);
         MqlDateTime tt;
         TimeToStruct(ServerToBenin(r.t), tt);
         string hm = StringFormat("%02d:%02d", tt.hour, tt.min);
         string stt;
         color cc;
         if(r.st == 2)      { stt = "a tenu · " + hm;  cc = C_BULL; }
         else if(r.st == 3) { stt = "a cédé · " + hm;  cc = C_BEAR; }
         else if(r.st == 1) { stt = "sur le niveau";   cc = C_WARN; }
         else               { stt = "à " + Num(r.dist, 1) + " ATR"; cc = C_T3; }
         if(x == g_cgFirst[sl])
            stt += "  · 1re";
         string id = "gr" + IntegerToString(row);
         Text(id + "_p", XL + 10, y, g_p[r.p].name + (r.dir > 0 ? " ▲" : " ▼"), r.p == g_cp ? C_T1 : C_T2, r.p == g_cp ? FONT_BOLD : FONT_TXT, 8);
         Text(id + "_l", XL + 102, y, r.lvl + " " + Num(r.lv, dg), C_T2, FONT_NUM, 8);
         Text(id + "_s", XL + 270, y, stt, cc, FONT_BOLD, 8);
         y += 15;
         row++;
         shown++;
        }
      if(hidden > 0)
        {
         Text("grx" + IntegerToString(sl), XL + 10, y, IntegerToString(hidden) + " autre" + (hidden > 1 ? "s" : "") + " encore loin de leur niveau (> 1,5 ATR)", C_T4, FONT_TXT, 7);
         y += 14;
        }
      y += 4;
     }
   y += Wrap("grr", XL, y, g_grRule, g_grCol, FONT_BOLD, 8, PW - 2 * XL, 15, 3);
   return y + 4;
  }

//==================================================================
//  v1.96 · CONCLUSION EN AVANCE — 1) le duel est-il en place ? 2) les niveaux des paires des deux
//  devises tiennent-ils ? Indépendante de la conclusion classique (règles et conviction).
//==================================================================
void BuildAvance()
  {
   g_avCode = 1;
   g_avTitle = "";
   g_avWhy = "";
   g_avDuel = "";
   g_avCol = C_WARN;
   if(!InpGroupShow || g_cp < 0 || g_strong < 0 || g_weak < 0)
      return;
   int ws = g_wins[g_strong], ww = g_wins[g_weak];
   int duel = (ws >= 6 && ww <= 1) ? 2 : ((ws <= 4 || ww >= 3) ? 0 : 1);     // 2 tenu · 1 fragile · 0 cassé
   g_avDuel = "Duel " + (duel == 2 ? "en place" : (duel == 1 ? "fragile" : "cassé")) + " : " + CCY[g_strong] + " " + IntegerToString(ws) + "/7 · "
              + CCY[g_weak] + " " + IntegerToString(ww) + "/7";
   int sS = (g_cgCcy[0] == g_strong) ? 0 : 1, sW = 1 - sS;
   int h = g_cgH[0] + g_cgH[1], b = g_cgB[0] + g_cgB[1];
   string who = "";
   if(g_cgB[sS] > g_cgH[sS] && g_cgB[sS] > 0)
      who = CCY[g_strong] + " s'essouffle (ses paires cèdent leurs niveaux)";
   if(g_cgB[sW] > g_cgH[sW] && g_cgB[sW] > 0)
      who += (who != "" ? " et " : "") + CCY[g_weak] + " remonte (ses paires cèdent leurs niveaux)";
   if(who == "" && h > 0)
      who = "les paires de " + CCY[g_strong] + " et de " + CCY[g_weak] + " tiennent leurs niveaux";
   int pct = g_grPct;
   if(pct < 0)
     {
      g_avCode = 1;
      g_avTitle = "ATTENDRE";
      g_avWhy = "Aucune paire des deux devises n'a encore réagi sur son niveau : la première réaction dira la suite.";
      g_avCol = C_WARN;
      return;
     }
   if(duel >= 1 && pct >= 60)
     {
      g_avCode = 0;
      g_avTitle = (duel == 2) ? "CONTINUATION" : "CONTINUATION · DUEL FRAGILE";
      g_avWhy = "Les niveaux tiennent (" + IntegerToString(pct) + " %) : la correction s'arrête sur les niveaux, " + who + ".";
      g_avCol = (duel == 2) ? C_BULL : C_WARN;
     }
   else if(duel == 2 && pct <= 40)
     {
      g_avCode = 1;
      g_avTitle = "ATTENDRE · CORRECTION PLUS PROFONDE";
      g_avWhy = "Le duel tient mais les niveaux cèdent (" + IntegerToString(pct) + " %) : " + who + ". Viser le niveau suivant.";
      g_avCol = C_WARN;
     }
   else if(duel <= 1 && pct <= 40)
     {
      g_avCode = 2;
      g_avTitle = (duel == 0) ? "RETOURNEMENT" : "RETOURNEMENT POSSIBLE";
      g_avWhy = "Le duel " + (duel == 0 ? "est cassé" : "faiblit") + " et les niveaux cèdent (" + IntegerToString(pct) + " %) : " + who + ".";
      g_avCol = C_BEAR;
     }
   else if(duel == 0)
     {
      g_avCode = 1;
      g_avTitle = "ATTENDRE · CONTRADICTION";
      g_avWhy = "Les niveaux tiennent (" + IntegerToString(pct) + " %) mais le duel est cassé : pas de continuation à chercher pour l'instant.";
      g_avCol = C_WARN;
     }
   else
     {
      g_avCode = 1;
      g_avTitle = "ATTENDRE";
      g_avWhy = "Le groupe est partagé (" + IntegerToString(pct) + " %) : attendre la réaction du prochain niveau.";
      g_avCol = C_WARN;
     }
  }

// la figure : 3 cases (continuation / attendre / retournement) + les réactions de chaque devise en carrés
int DrawAvance(int y)
  {
   if(!InpGroupShow || g_avTitle == "")
      return y;
   y = SectionTitle("avt", y, "EN AVANCE · DUEL + NIVEAUX DES PAIRES DES DEUX DEVISES", g_avDuel);
   string lab[3] = {"CONTINUATION","ATTENDRE","RETOURNEMENT"};
   color  lc[3]  = {C_BULL, C_WARN, C_BEAR};
   color  lbg[3] = {C_BULL_BG, C_WARN_BG, C_BEAR_BG};
   int w = (PW - 2 * XL - 12) / 3;
   for(int k = 0; k < 3; k++)
     {
      bool on = (k == g_avCode);
      int x = XL + k * (w + 6);
      Rect("av_b" + IntegerToString(k), x, y, w, 26, on ? lbg[k] : C_CELL, on ? lc[k] : C_LINE);
      Text("av_t" + IntegerToString(k), x + w / 2, y + 6, lab[k], on ? lc[k] : C_T4, on ? FONT_BOLD : FONT_TXT, 8, ANCHOR_UPPER);
     }
   y += 32;
   Text("av_ti", XL, y, g_avTitle, g_avCol, FONT_BOLD, 10);
   y += 20;
   y += Wrap("av_w", XL, y, g_avWhy, C_T1, FONT_TXT, 8, PW - 2 * XL, 15, 3);
   // carrés : vert = a tenu, rouge = a cédé, ambre = sur le niveau, gris = en route
   for(int sl = 0; sl < 2; sl++)
     {
      int c = g_cgCcy[sl];
      string id = "avq" + IntegerToString(sl);
      Text(id + "_n", XL, y + 2, CCY[c] + (g_cgSgn[sl] > 0 ? " fort" : " faible"), g_cgSgn[sl] > 0 ? C_BULL : C_BEAR, FONT_BOLD, 8);
      int x = XL + 80;
      for(int i = 0; i < g_cgN[sl]; i++)
        {
         int st = g_cg[sl][i].st;
         color qc = (st == 2) ? C_BULL : (st == 3 ? C_BEAR : (st == 1 ? C_WARN : C_LINE));
         Rect(id + "_" + IntegerToString(i), x, y + 3, 12, 12, qc, qc);
         x += 16;
        }
      Text(id + "_c", x + 6, y + 2, IntegerToString(g_cgH[sl]) + " tenu · " + IntegerToString(g_cgB[sl]) + " cédé", C_T2, FONT_TXT, 8);
      y += 18;
     }
   Text("av_lg", XL, y, "carré vert = a tenu son niveau · rouge = a cédé · ambre = sur le niveau · gris = en route", C_T4, FONT_TXT, 7);
   return y + 20;
  }

//==================================================================
//  v1.98 · STRATÉGIE DES NIVEAUX — ACHETER / VENDRE CHAQUE DEVISE (indépendante du duel)
//  Pour chaque paire : le prix arrive sur un de SES niveaux clés (P, R/S, Ouv, H/B veille, Ouv sem),
//  puis repart d'au moins 1 ATR M15 : vers le haut ou vers le bas (rejet = il repart du côté d'où il
//  venait, cassure = il traverse). Le sens du départ est un vote pour les deux devises :
//  la paire part vers le haut = la devise de base monte, la devise de cotation baisse.
//  Chaque devise additionne les votes de ses 7 paires (la dernière réaction de chaque paire, sur la
//  fenêtre) → ACHETER, VENDRE ou ATTENDRE. Le duel est affiché à côté, seulement pour comparer.
//==================================================================
struct PairRx
  {
   int      dep;      // +1 repart vers le haut · -1 vers le bas · 0 pas de réaction récente
   int      kind;     // 1 rejet · 2 cassure
   int      on;       // 1 = le prix est sur un niveau maintenant (réaction pas encore faite)
   string   lvl;
   double   lv;
   datetime t;
  };
PairRx   g_rx[28];
int      g_cvUp[8], g_cvDn[8], g_cvDec[8];
int      g_cvMemo[8], g_cvMemoU[8], g_cvMemoD[8];   // v1.99 : dernière lecture connue de chaque devise
datetime g_cvMemoT[8];
bool     g_cvStale[8];   // votes par devise · décision +1 acheter / -1 vendre / 0 attendre / -9 pas de réaction
string   g_decPair = "", g_decWhy = "";
color    g_decCol = clrSilver;

void PairReact(const int i, PairRx &R)
  {
   R.dep = 0;
   R.kind = 0;
   R.on = 0;
   R.lvl = "";
   R.lv = 0;
   R.t = 0;
   int n = g_m5n[i];
   double a = g_atr15[i];
   if(!g_p[i].exists || n < 30 || a <= 0)
      return;
   double L[];
   string N[];
   int nl = TnLevels(g_p[i].sym, L, N);
   if(nl == 0)
      return;
   datetime d0 = iTime(g_p[i].sym, PERIOD_D1, 0);
   int s0 = n - 1;
   while(s0 > 0 && g_pb[i].r[s0 - 1].time >= d0)
      s0--;
   int last = n - 2;
   int bestRm = -1;
   int lastTouch[];
   ArrayResize(lastTouch, nl);
   ArrayInitialize(lastTouch, -999);
   for(int k = s0 + 1; k <= last; k++)
     {
      double ck = g_pb[i].r[k].close;
      for(int q = 0; q < nl; q++)
        {
         if(MathAbs(ck - L[q]) > InpGrpArriveAtr * a || k - lastTouch[q] < 12)
            continue;
         // d'où vient le prix ? (au moins 1 ATR au-dessus ou au-dessous dans l'heure)
         int from = 0;
         for(int m = MathMax(s0, k - 12); m < k; m++)
           {
            double dv = g_pb[i].r[m].close - L[q];
            if(dv >= InpGrpAwayAtr * a)
               from = 1;
            if(dv <= -InpGrpAwayAtr * a)
               from = -1;
           }
         if(from == 0)
            continue;
         lastTouch[q] = k;
         int dep = 0, kind = 0, rm = -1;
         for(int m = k + 1; m <= last; m++)
           {
            double v = (g_pb[i].r[m].close - L[q]) / a * from;   // > 0 = repart du côté d'où il venait
            if(v >= InpGrpHoldAtr)
              {
               dep = from;
               kind = 1;
               rm = m;
               break;
              }
            if(v <= -InpGrpBreakAtr)
              {
               dep = -from;
               kind = 2;
               rm = m;
               break;
              }
           }
         if(dep == 0)
           {
            if(last - k <= 6)
              {
               R.on = 1;                  // arrivé il y a moins de 30 min, pas encore reparti
               R.lvl = N[q];
               R.lv = L[q];
               R.t = g_pb[i].r[k].time;
              }
            continue;
           }
         if(rm >= bestRm)                    // v2.15 : la dernière réaction depuis l'ouverture du jour, sans fenêtre de temps
           {
            bestRm = rm;
            R.dep = dep;
            R.kind = kind;
            R.lvl = N[q];
            R.lv = L[q];
            R.t = g_pb[i].r[rm].time;
            R.on = 0;
           }
        }
     }
   // v2.15 : une cassure annulée si le prix retraverse le niveau (0,6 ATR derrière) -> la famille passe contre son sens
   if(R.dep != 0 && bestRm >= 0)
     {
      for(int m = bestRm + 1; m <= last; m++)
        {
         if((g_pb[i].r[m].close - R.lv) / a * R.dep <= -InpGrpBreakAtr)
           {
            R.dep = -R.dep;
            R.kind = 2;
            R.lvl = R.lvl + " repassé";
            R.t = g_pb[i].r[m].time;
            break;
           }
        }
     }
  }

//==================================================================
//  v2.14 · LECTURE DES DEVISES (règles de Bil, Cahier de coach)
//  1. Sens principal (v2.16) = moyenne de la devise contre ses 7 paires depuis l'ouverture :
//     au-dessus = ACHAT, en dessous = VENTE. Le duel (x/7) reste affiché à côté.
//  2. Chaque famille (ses 7 paires), dernière réaction à un niveau, lue dans le sens principal :
//     cassé dans son sens = AVANCE · rejet dans son sens = TIENT · repart contre son sens = RECULE.
//  3. Force : impulsion depuis l'ouverture et ce qu'elle a rendu depuis son extrême (ATR M15).
//  Lecture (v2.17) : TENDANCE (< 38 %, moins de 4 familles qui cèdent) · CORRECTION (38-62 % ou 4+ cèdent)
//            · CORR. PROFONDE (62-100 %) · RETOURNEMENT (> 100 % : repassé derrière l'impulsion) · SANS ÉLAN
//==================================================================
int    g_svSens[8], g_svRef[8], g_svWins[8], g_svRead[8];
int    g_svAv[8], g_svTi[8], g_svRe[8];          // masques des devises d'en face (bit = index CCY)
int    g_svNAv[8], g_svNTi[8], g_svNRe[8];
double g_svAvg[8], g_svImp[8], g_svRatio[8];

string SvReadTxt(const int r)
  {
   switch(r)
     {
      case 0: return "TENDANCE";
      case 1: return "CORRECTION";
      case 2: return "CORR. PROFONDE";
      case 3: return "RETOURNEMENT";
      case 4: return "SANS ÉLAN";
      case 5: return "FLOU";
      case 6: return "CORR. VEILLE";
     }
   return "—";
  }
color SvReadCol(const int r)
  {
   switch(r)
     {
      case 0: return C_BULL;
      case 1: return C_WARN;
      case 2: return C_WARN;
      case 3: return C_BEAR;
      case 6: return C_WARN;
     }
   return C_T3;
  }
string SvMaskTxt(const int m)
  {
   string t = "";
   for(int k = 0; k < 8; k++)
      if((m & (1 << k)) != 0)
         t += (t == "" ? "" : " ") + CCY[k];
   return t == "" ? "—" : t;
  }

// trajet de la devise depuis l'ouverture du jour, en ATR M15 (moyenne de ses 7 paires, signées pour elle)
bool SvPath(const int c, const int S, double &imp, double &ratio)
  {
   imp = 0;
   ratio = 0;
   int ref = -1;
   for(int i = 0; i < 28; i++)
      if(g_p[i].exists && (g_p[i].b == c || g_p[i].q == c) && g_m5n[i] >= 40 && g_atr15[i] > 0)
        {
         ref = i;
         break;
        }
   if(ref < 0 || S == 0)
      return false;
   datetime d0 = iTime(g_p[ref].sym, PERIOD_D1, 0);
   int n = g_m5n[ref];
   int k0 = n - 1;
   while(k0 > 0 && g_pb[ref].r[k0 - 1].time >= d0)
      k0--;
   int ptr[28];
   double o0[28];
   bool use[28];
   for(int i = 0; i < 28; i++)
     {
      use[i] = (g_p[i].exists && (g_p[i].b == c || g_p[i].q == c) && g_m5n[i] >= 40 && g_atr15[i] > 0);
      ptr[i] = 0;
      o0[i] = use[i] ? iOpen(g_p[i].sym, PERIOD_D1, 0) : 0;
      if(o0[i] <= 0)
         use[i] = false;
     }
   double best = 0, lastV = 0;
   bool any = false;
   for(int k = k0; k < n; k++)
     {
      datetime t = g_pb[ref].r[k].time;
      double sum = 0;
      int cnt = 0;
      for(int i = 0; i < 28; i++)
        {
         if(!use[i])
            continue;
         int m = g_m5n[i];
         while(ptr[i] + 1 < m && g_pb[i].r[ptr[i] + 1].time <= t)
            ptr[i]++;
         if(g_pb[i].r[ptr[i]].time > t)
            continue;
         double v = (g_pb[i].r[ptr[i]].close - o0[i]) / g_atr15[i];
         sum += (g_p[i].b == c) ? v : -v;
         cnt++;
        }
      if(cnt < 4)
         continue;
      lastV = S * sum / cnt;
      if(lastV > best)
         best = lastV;
      any = true;
     }
   if(!any)
      return false;
   imp = best;
   ratio = (best > 0) ? (best - lastV) / best : 0;
   return true;
  }

void BuildSens()
  {
   bool fad = FadFresh();
   for(int c = 0; c < 8; c++)
     {
      int w = fad ? (int)FadGet(CCY[c], "wins") : (g_duelReady ? g_wins[c] : -1);
      double avg = fad ? FadGet(CCY[c], "avg") : g_avg[c];
      int camp = (w >= 5) ? 1 : ((w >= 0 && w <= 2) ? -1 : 0);
      int pos = (avg > 0) ? 1 : (avg < 0 ? -1 : 0);
      g_svWins[c] = w;
      g_svAvg[c] = avg;
      // v2.16 (Bil) : la tendance de la devise = sa moyenne contre ses 7 paires depuis l'ouverture ; le duel reste à côté
      g_svSens[c] = pos;
      g_svRef[c] = pos;
      g_svAv[c] = 0;
      g_svTi[c] = 0;
      g_svRe[c] = 0;
      g_svNAv[c] = 0;
      g_svNTi[c] = 0;
      g_svNRe[c] = 0;
      int S = g_svRef[c];
      for(int i = 0; i < 28; i++)
        {
         if(!g_p[i].exists || (g_p[i].b != c && g_p[i].q != c) || g_rx[i].dep == 0 || S == 0)
            continue;
         int other = (g_p[i].b == c) ? g_p[i].q : g_p[i].b;
         int cs = (g_p[i].b == c) ? g_rx[i].dep : -g_rx[i].dep;
         if(cs == S && g_rx[i].kind == 2)
           {
            g_svAv[c] |= (1 << other);
            g_svNAv[c]++;
           }
         else if(cs == S)
           {
            g_svTi[c] |= (1 << other);
            g_svNTi[c]++;
           }
         else
           {
            g_svRe[c] |= (1 << other);
            g_svNRe[c]++;
           }
        }
      double imp = 0, ratio = 0;
      bool okp = SvPath(c, S, imp, ratio);
      g_svImp[c] = imp;
      g_svRatio[c] = ratio;
      int rd;
      if(S == 0)
         rd = -1;
      else if(g_svSens[c] == 0)
         rd = 5;
      else if(!okp || imp < 0.5)
         rd = 4;
      else if(ratio > 1.0)                 // v2.17 : seul le prix repassé derrière l'impulsion fait un retournement
         rd = 3;                            //         (les familles seules ne suffisent plus : test 12 mois, aucun pouvoir prédictif)
      else if(ratio > 0.62)
         rd = 2;
      else if(ratio >= 0.38 || g_svNRe[c] >= 4)   // v2.17 : beaucoup de familles qui cèdent = correction, pas retournement
         rd = 1;
      else
         rd = 0;
      // v2.20 : la règle « correction de la veille » est retirée (test 12 mois : ces setups sont parmi les meilleurs) ;
      //         on garde seulement les parenthèses (1re / 8e de la veille) pour l'information
      g_svRead[c] = rd;
      // décision gardée pour la conclusion : on suit le sens tant que c'est une tendance ou une correction normale
      g_cvDec[c] = (rd == 0 || rd == 1) ? g_svSens[c] : (rd == -1 ? -9 : 0);
      // pont vers Résumé (masques dans l'ordre EUR GBP AUD NZD USD CAD CHF JPY)
      string k = "FAA_sv_" + CCY[c] + "_";
      GlobalVariableSet(k + "sens", g_svSens[c]);
      GlobalVariableSet(k + "read", rd);
      GlobalVariableSet(k + "ratio", ratio * 100.0);
      GlobalVariableSet(k + "av", g_svAv[c]);
      GlobalVariableSet(k + "ti", g_svTi[c]);
      GlobalVariableSet(k + "re", g_svRe[c]);
     }
   GlobalVariableSet("FAA_sv_time", (double)TimeCurrent());
  }

// ce que la devise c implique pour la paire (c contre l'autre devise o)
string SvImplication(const int c, const int o, const string pn)
  {
   if(g_svRef[c] == 0 || g_svNRe[c] == 0)
      return "";
   if((g_svRe[c] & (1 << o)) != 0)
      return CCY[c] + " va contre son sens justement face à " + CCY[o] + " : " + pn + " corrige.";
   return CCY[c] + " va contre son sens face à " + SvMaskTxt(g_svRe[c]) + ", pas face à " + CCY[o] + " : " + pn + " corrige moins.";
  }

void BuildDecision()
  {
   g_decPair = "";
   g_decWhy = "";
   g_decCol = C_T2;
   for(int c = 0; c < 8; c++)
     {
      g_cvUp[c] = 0;
      g_cvDn[c] = 0;
      g_cvDec[c] = -9;
     }
   if(!InpGroupShow)
      return;
   for(int i = 0; i < 28; i++)
     {
      PairReact(i, g_rx[i]);
      if(g_rx[i].dep == 0)
         continue;
      int b = g_p[i].b, q = g_p[i].q;
      if(g_rx[i].dep > 0)
        {
         g_cvUp[b]++;
         g_cvDn[q]++;
        }
      else
        {
         g_cvDn[b]++;
         g_cvUp[q]++;
        }
     }
   BuildSens();                          // v2.14 : sens principal + niveaux + familles (remplace le simple vote)
   for(int c = 0; c < 8; c++)
      g_cvStale[c] = false;
   if(g_cp < 0)
      return;
   int b = g_p[g_cp].b, q = g_p[g_cp].q, db = g_cvDec[b], dq = g_cvDec[q];
   string pn = g_p[g_cp].name;
   if(db == 1 && dq == -1)
     {
      g_decPair = "ACHETER " + pn;
      g_decWhy = CCY[b] + " à acheter et " + CCY[q] + " à vendre (sens, niveaux, familles).";
      g_decCol = C_BULL;
     }
   else if(db == -1 && dq == 1)
     {
      g_decPair = "VENDRE " + pn;
      g_decWhy = CCY[b] + " à vendre et " + CCY[q] + " à acheter (sens, niveaux, familles).";
      g_decCol = C_BEAR;
     }
   else if(db == dq && db != 0 && db != -9)
     {
      g_decPair = "RIEN SUR " + pn;
      g_decWhy = CCY[b] + " et " + CCY[q] + " vont dans le même sens : la paire n'a pas de direction.";
      g_decCol = C_T2;
     }
   else
     {
      g_decPair = "ATTENDRE SUR " + pn;
      string w = "";
      if(db == 0 || db == -9)
         w = CCY[b];
      if(dq == 0 || dq == -9)
         w += (w != "" ? " et " : "") + CCY[q];
      g_decWhy = w + " sans sens clair pour l'instant (" + (db == -9 || db == 0 ? SvReadTxt(g_svRead[b]) : SvReadTxt(g_svRead[q])) + ").";
      g_decCol = C_WARN;
     }
   g_decWhy += " " + SvImplication(b, q, pn) + " " + SvImplication(q, b, pn);   // v2.14 : contre qui chaque devise recule
  }

string DecTxt(const int d) { return d == 1 ? "ACHETER" : (d == -1 ? "VENDRE" : (d == 0 ? "ATTENDRE" : "—")); }
color  DecCol(const int d) { return d == 1 ? C_BULL : (d == -1 ? C_BEAR : (d == 0 ? C_WARN : C_T4)); }

int DrawDecision(int y)
  {
   if(!InpGroupShow)
      return y;
   y = SectionTitle("dct", y, "LECTURE DES DEVISES · SENS, NIVEAUX, FAMILLES",
                    "dernière réaction de chaque paire depuis 23h · duel de Devises");
   int c0 = XL, c1 = XL + 38, c2 = XL + 118, c3 = XL + 238, c4 = XL + 333, c5 = XL + 428, c6 = XL + 466;
   Text("dch0", c0, y, "Devise", C_T3, FONT_TXT, 7);
   Text("dch1", c1, y, "Sens", C_T3, FONT_TXT, 7);
   Text("dch2", c2, y, "Dans son sens", C_T3, FONT_TXT, 7);
   Text("dch3", c3, y, "Tient", C_T3, FONT_TXT, 7);
   Text("dch4", c4, y, "Contre son sens", C_T3, FONT_TXT, 7);
   Text("dch5", c5, y, "Corr.", C_T3, FONT_TXT, 7);
   Text("dch6", c6, y, "Lecture", C_T3, FONT_TXT, 7);
   y += 15;
   // les devises dans l'ordre du duel (x/7 puis moyenne)
   int ord[8];
   for(int k = 0; k < 8; k++)
      ord[k] = k;
   for(int x = 0; x < 8; x++)
      for(int z = x + 1; z < 8; z++)
         if(g_svWins[ord[z]] > g_svWins[ord[x]] || (g_svWins[ord[z]] == g_svWins[ord[x]] && g_svAvg[ord[z]] > g_svAvg[ord[x]]))
           {
            int t = ord[x];
            ord[x] = ord[z];
            ord[z] = t;
           }
   for(int k = 0; k < 8; k++)
     {
      int c = ord[k];
      bool mine = (g_cp >= 0 && (c == g_p[g_cp].b || c == g_p[g_cp].q));
      string id = "dc" + IntegerToString(k);
      if(mine)
         Rect(id + "_bg", XL - 4, y - 2, PW - 2 * XL + 8, 17, C_CELL, C_CELL);
      int yr = FadFresh() ? (int)FadGet(CCY[c], "yr") : 0;        // v2.19 : 1re / 8e de la veille entre parenthèses
      Text(id + "_c", c0, y, (yr == 1 || yr == 8) ? "(" + CCY[c] + ")" : CCY[c], mine ? C_T1 : C_T2, FONT_BOLD, 8);
      int sv = g_svSens[c];
      string st = (sv > 0 ? "ACHAT " : (sv < 0 ? "VENTE " : "À PLAT ")) + (g_svWins[c] >= 0 ? IntegerToString(g_svWins[c]) + "/7" : "");
      Text(id + "_d", c1, y, st, sv > 0 ? C_BULL : (sv < 0 ? C_BEAR : C_T3), FONT_BOLD, 8);
      // v2.15 : flèche dans le sens réel de la devise (achat : ▲ dans son sens · vente : ▼ dans son sens)
      int rf = g_svRef[c];
      string up = (rf >= 0) ? "▲ " : "▼ ", dn = (rf >= 0) ? "▼ " : "▲ ";
      Text(id + "_t", c2, y, Fit(g_svNAv[c] > 0 ? up + SvMaskTxt(g_svAv[c]) : "—", FONT_SYM, 8, 112), g_svNAv[c] > 0 ? C_BULL : C_T4, FONT_SYM, 8);
      Text(id + "_w", c3, y, Fit(SvMaskTxt(g_svTi[c]), FONT_TXT, 8, 90), g_svNTi[c] > 0 ? C_T1 : C_T4, FONT_TXT, 8);
      Text(id + "_k", c4, y, Fit(g_svNRe[c] > 0 ? dn + SvMaskTxt(g_svRe[c]) : "—", FONT_SYM, 8, 90), g_svNRe[c] >= 2 ? C_BEAR : (g_svNRe[c] == 1 ? C_WARN : C_T4), FONT_SYM, 8);
      string ct = (g_svRead[c] >= 0 && g_svRead[c] <= 3) ? IntegerToString((int)MathRound(g_svRatio[c] * 100)) + " %" : "—";
      Text(id + "_r", c5, y, ct, C_T2, FONT_NUM, 8);
      Text(id + "_l", c6, y, SvReadTxt(g_svRead[c]), SvReadCol(g_svRead[c]), FONT_BOLD, 8);
      y += 16;
     }
   y += 4;
   if(g_decPair != "")
     {
      Text("dc_p", XL, y, g_decPair, g_decCol, FONT_BOLD, 11);
      y += 20;
      y += Wrap("dc_w", XL, y, g_decWhy, C_T1, FONT_TXT, 8, PW - 2 * XL, 15, 4);
     }
   // le détail des deux devises de la paire : quelle paire a fait quoi, sur quel niveau
   if(g_cp >= 0)
     {
      int row = 0;
      for(int s = 0; s < 2; s++)
        {
         int c = (s == 0) ? g_p[g_cp].b : g_p[g_cp].q;
         for(int i = 0; i < 28 && row < 14; i++)
           {
            if(!g_p[i].exists || (g_p[i].b != c && g_p[i].q != c))
               continue;
            if(s == 1 && (g_p[i].b == g_p[g_cp].b || g_p[i].q == g_p[g_cp].b))
               continue;                  // déjà listée avec la première devise
            PairRx r = g_rx[i];
            if(r.dep == 0 && r.on == 0)
               continue;
            int dg = (int)SymbolInfoInteger(g_p[i].sym, SYMBOL_DIGITS);
            MqlDateTime tt;
            TimeToStruct(ServerToBenin(r.t), tt);
            string what;
            color wc;
            if(r.on == 1)
              {
               what = "sur le niveau, pas encore reparti";
               wc = C_WARN;
              }
            else
              {
               what = (r.kind == 1 ? "rejet" : "cassure") + string(r.dep > 0 ? " vers le haut" : " vers le bas");
               int cs = (g_p[i].b == c) ? r.dep : -r.dep;
               what += " → " + CCY[c] + (cs > 0 ? " monte" : " baisse");
               wc = (cs > 0) ? C_BULL : C_BEAR;
              }
            string id = "dr" + IntegerToString(row);
            Text(id + "_p", XL + 10, y, g_p[i].name, i == g_cp ? C_T1 : C_T2, i == g_cp ? FONT_BOLD : FONT_TXT, 8);
            int agm = (int)((TimeCurrent() - r.t) / 60);
            Text(id + "_l", XL + 80, y, Fit(r.lvl + " " + Num(r.lv, dg) + " · " + StringFormat("%02d:%02d", tt.hour, tt.min)
                                        + " (" + (agm < 60 ? IntegerToString(agm) + " min" : IntegerToString(agm / 60) + " h" + StringFormat("%02d", agm % 60)) + ")", FONT_NUM, 8, 196),
                 agm > 120 ? C_T4 : C_T3, FONT_NUM, 8);
            Text(id + "_s", XL + 280, y, what, wc, FONT_TXT, 8);
            y += 15;
            row++;
           }
        }
     }
   return y + 6;
  }

//==================================================================
//  v1.99 · PROFONDEUR PROBABLE DE LA CORRECTION
//  Test 12 mois, 12 949 corrections sur les paires de la grille (duel tenu) :
//  62 % s'arrêtent avant le 1er niveau derrière le prix, 24 % sur le 1er, 9 % sur le 2e,
//  5 % sur le 3e ou plus. Ce qui décide surtout : la distance du 1er niveau (en ATR M15).
//  Chance d'atteindre le 1er / 2e / 3e niveau selon la distance du 1er :
//    < 0,5 ATR : 87 / 23 / 8 %   0,5–1 : 60 / 19 / 7 %   1–2 : 45 / 17 / 5 %   > 2 : 22 / 10 / 3 %
//==================================================================
string g_dep[6];
color  g_depCol[6];

void BuildDepth()
  {
   for(int k = 0; k < 6; k++)
     {
      g_dep[k] = "";
      g_depCol[k] = C_T2;
     }
   if(!InpDepthShow || g_cp < 0 || g_dir == 0)
      return;
   double a = g_atr15[g_cp];
   double o = iOpen(_Symbol, PERIOD_D1, 0), hi = iHigh(_Symbol, PERIOD_D1, 0), lo = iLow(_Symbol, PERIOD_D1, 0);
   MqlTick t;
   if(a <= 0 || o <= 0 || !SymbolInfoTick(_Symbol, t))
      return;
   int side = g_dir, dg = _Digits;
   double px = (side > 0) ? t.bid : t.ask;
   double H = (side > 0) ? hi : lo;
   double imp = side * (H - o) / a, pull = side * (H - px) / a;
   if(imp < 1.0)
     {
      g_dep[0] = "Pas encore d'impulsion dans le sens du duel depuis l'ouverture (" + Num(imp, 1) + " ATR).";
      return;
     }
   double L[];
   string N[];
   int n = TnLevels(_Symbol, L, N);
   // niveaux derrière le prix, du plus proche au plus loin (jusqu'à 1 ATR derrière l'ouverture)
   double dl[];
   int il[];
   ArrayResize(dl, 0);
   ArrayResize(il, 0);
   for(int q = 0; q < n; q++)
     {
      double d = side * (px - L[q]);
      if(d <= 0.1 * a || side * (L[q] - o) < -1.0 * a)
         continue;
      int m = ArraySize(dl);
      ArrayResize(dl, m + 1);
      ArrayResize(il, m + 1);
      dl[m] = d;
      il[m] = q;
     }
   int m = ArraySize(dl);
   for(int x = 0; x < m; x++)
      for(int y = x + 1; y < m; y++)
         if(dl[y] < dl[x])
           {
            double td = dl[x];
            dl[x] = dl[y];
            dl[y] = td;
            int ti = il[x];
            il[x] = il[y];
            il[y] = ti;
           }
   g_dep[0] = "Impulsion " + Num(imp, 1) + " ATR depuis l'ouverture · repli actuel " + Num(MathMax(0, pull), 1) + " ATR ("
              + IntegerToString((int)MathRound(100.0 * MathMax(0, pull) / imp)) + " %)";
   g_depCol[0] = C_T1;
   if(m == 0)
     {
      g_dep[1] = "Aucun niveau clé derrière le prix avant l'ouverture : correction sans repère.";
      return;
     }
   double d1 = dl[0] / a;
   int b = (d1 < 0.5) ? 0 : (d1 < 1.0 ? 1 : (d1 < 2.0 ? 2 : 3));
   int P1[4] = {87, 60, 45, 22}, P2[4] = {23, 19, 17, 10}, P3[4] = {8, 7, 5, 3};
   int pr[3];
   pr[0] = P1[b];
   pr[1] = P2[b];
   pr[2] = P3[b];
   for(int k = 0; k < 3 && k < m; k++)
     {
      g_dep[1 + k] = IntegerToString(k + 1) + (k == 0 ? "er" : "e") + " niveau  " + N[il[k]] + " " + Num(L[il[k]], dg) + "  à " + Num(dl[k] / a, 1)
                     + " ATR  →  " + IntegerToString(pr[k]) + " % de chances d'être touché";
      g_depCol[1 + k] = (pr[k] >= 60) ? C_BULL : (pr[k] >= 20 ? C_WARN : C_T3);
     }
   if(pr[0] >= 60 && m >= 2)
     {
      g_dep[4] = "→ Le 1er niveau a de fortes chances d'être le bon. Pour te protéger : ½ sur " + N[il[0]] + ", ½ sur " + N[il[1]]
                 + ", un seul stop derrière " + N[il[1]] + ".";
      g_depCol[4] = C_BULL;
     }
   else if(pr[0] >= 60)
     {
      g_dep[4] = "→ Le 1er niveau a de fortes chances d'être touché : c'est la zone à surveiller.";
      g_depCol[4] = C_BULL;
     }
   else
     {
      g_dep[4] = "→ Le 1er niveau est loin : la correction s'arrête souvent avant. Surveiller la cassure du plus haut ou un rejet plus haut.";
      g_depCol[4] = C_WARN;
     }
   if(m >= 3)
      g_dep[5] = "Attendre " + N[il[2]] + " (3e niveau) = rater la plupart des corrections : il n'est touché que " + IntegerToString(pr[2]) + " % du temps.";
  }

int DrawDepth(int y)
  {
   if(!InpDepthShow || g_dep[0] == "")
      return y;
   y = SectionTitle("dpt", y, "PROFONDEUR PROBABLE DE LA CORRECTION", "test 12 mois · 12 949 corrections");
   for(int k = 0; k < 6; k++)
     {
      if(g_dep[k] == "")
         continue;
      if(k >= 4)
         y += Wrap("dp" + IntegerToString(k), XL, y, g_dep[k], g_depCol[k], k == 4 ? FONT_BOLD : FONT_TXT, 8, PW - 2 * XL, 15, 2);
      else
        {
         Text("dp" + IntegerToString(k), XL, y, Fit(g_dep[k], FONT_TXT, 8, PW - 2 * XL), g_depCol[k], k == 0 ? FONT_BOLD : FONT_TXT, 8);
         y += 16;
        }
     }
   return y + 4;
  }

//==================================================================
//  v2.00 · CONTINUATION / RETOURNEMENT — pour la forte et la faible de la paire
//  Test 12 mois (indices de devises à la Mataf, 28 paires) :
//  RETOURNEMENT (le duel casse dans les 2 h) : 8 % sans signe, 20 % avec 1, 26 % avec 2, 30 % avec 3+.
//    Signes : duel à 6/7 (1/7) au lieu de 7/7 (0/7) · repli > 1,5 ATR M15 depuis le plus haut des 2 h
//    · ≥ 3 paires de la devise qui rejettent ou cassent leurs zones contre elle · divergence au sommet H1.
//  CONTINUATION : seuls deux signaux ont fait leurs preuves :
//    la paire sur sa zone avec confluence ou divergence + seule la paire recule → 61 % (63 / 59)
//    la devise en fin de correction H1 (creux plus bas, MACD plus haut) → 60 % (60 / 61), sur quelques heures.
//  Le reste (alignement des UT, incohérences, M5 contre) ne prédit rien : affiché comme état seulement.
//==================================================================
int    g_gC[2], g_gCamp[2], g_gWins[2], g_gRisk[2], g_gSigns[2];
bool   g_gHeld[2], g_gFin[2], g_gTop[2], g_gSix[2], g_gZones[2], g_gDeep[2];
double g_gPull[2];
int    g_gAgainst[2];
bool   g_gOk = false;
bool   g_gFad = false;                 // v2.02 : chiffres lus dans l'indicateur Devises
//==================================================================
//  PONT · ForexAverage Devises (lit ce que l'indicateur Devises publie ; s'il n'est pas lancé, rien ne change)
//==================================================================
bool   FadFresh() { return GlobalVariableCheck("FAD_time") && (TimeCurrent() - (datetime)GlobalVariableGet("FAD_time")) <= 180; }
double FadGet(const string c, const string k) { string n = "FAD_" + c + "_" + k; return GlobalVariableCheck(n) ? GlobalVariableGet(n) : 0; }
string FadLine(const string c)
  {
   string tf[4] = {"M5", "M15", "H1", "H4"};
   string f = "", m = "";
   for(int k = 0; k < 4; k++)
     {
      int v = (int)FadGet(c, "f" + tf[k]);
      f += (v > 0) ? "+" : (v < 0 ? "-" : "~");
      v = (int)FadGet(c, "m" + tf[k]);
      m += (v > 0) ? "+" : (v < 0 ? "-" : "~");
     }
   string s = c + " " + IntegerToString((int)FadGet(c, "wins")) + "/7 · force " + f + " · momentum " + m;
   if((int)FadGet(c, "camp") != 0)
      s += " · fin corr. H1 " + (FadGet(c, "fin") > 0 ? "OUI (60 %)" : "non") + " · retournement " + IntegerToString((int)FadGet(c, "risk")) + " %";
   else
      s += " · hors camp";
   return s;
  }
int FadLevel(const string c)       // 2 risque fort · 1 moyen · 0 rien · -1 fin de correction (continuation)
  {
   if((int)FadGet(c, "camp") == 0)
      return 0;
   int r = (int)FadGet(c, "risk");
   if(r >= 26)
      return 2;
   if(r >= 20)
      return 1;
   return (FadGet(c, "fin") > 0) ? -1 : 0;
  }


double EmaStep(const double prev, const double x, const int n) { return prev + (x - prev) * 2.0 / (n + 1.0); }

// indice H1 de la devise (moyenne de ses 7 paires, en points de base), orienté dans son camp
bool CcyH1(const int c, const int camp, double &y[], double &o[])
  {
   int n = 200;
   ArrayResize(y, n);
   ArrayInitialize(y, 0);
   int used = 0;
   for(int p = 0; p < 28; p++)
     {
      if(!g_p[p].exists || (g_p[p].b != c && g_p[p].q != c))
         continue;
      double cl[];
      if(CopyClose(g_p[p].sym, PERIOD_H1, 1, n, cl) != n)
         continue;
      double sg = (g_p[p].b == c) ? 1.0 : -1.0;
      for(int i = 0; i < n; i++)
         y[i] += sg * MathLog(cl[i]) * 1e4;
      used++;
     }
   if(used < 5)
      return false;
   double e12 = 0, e26 = 0;
   ArrayResize(o, n);
   for(int i = 0; i < n; i++)
     {
      y[i] = camp * y[i] / used;
      e12 = (i == 0) ? y[i] : EmaStep(e12, y[i], 12);
      e26 = (i == 0) ? y[i] : EmaStep(e26, y[i], 26);
      o[i] = e12 - e26;
     }
   return true;
  }

// dernier couple de creux (lows=true) ou de sommets, confirmé il y a moins de 6 bougies H1
bool H1Div(const double &y[], const double &o[], const bool lows)
  {
   int n = ArraySize(y), K = 3, a = -1, b = -1;
   for(int i = K; i < n - K; i++)
     {
      bool piv = true;
      for(int j = i - K; j <= i + K && piv; j++)
         if(j != i && (lows ? y[j] < y[i] : y[j] > y[i]))
            piv = false;
      if(piv)
        {
         a = b;
         b = i;
        }
     }
   if(a < 0 || b - a > 40 || (n - 1) - (b + K) >= 6)
      return false;
   if(lows)
      return (y[b] < y[a] && o[b] > o[a]);       // creux plus bas, MACD plus haut : la correction s'épuise
   return (y[b] > y[a] && o[b] < o[a]);          // sommet plus haut, MACD plus bas
  }

// repli de l'indice M5 depuis son plus haut des 2 h, en ATR M15 de l'indice
double CcyPull(const int c, const int camp)
  {
   int L = 150;
   double idx[];
   ArrayResize(idx, L);
   ArrayInitialize(idx, 0);
   int used = 0;
   for(int p = 0; p < 28; p++)
     {
      if(!g_p[p].exists || (g_p[p].b != c && g_p[p].q != c))
         continue;
      int n = g_m5n[p];
      if(n < L + 1)
         continue;
      double sg = (g_p[p].b == c) ? 1.0 : -1.0;
      for(int k = 0; k < L; k++)
         idx[k] += sg * MathLog(g_pb[p].r[n - L + k].close) * 1e4;
      used++;
     }
   if(used < 5)
      return 0;
   for(int k = 0; k < L; k++)
      idx[k] = camp * idx[k] / used;
   double atr = 0;
   bool first = true;
   for(int k = 3; k < L; k += 3)
     {
      double tr = MathAbs(idx[k] - idx[k - 3]);
      atr = first ? tr : atr + (tr - atr) / 14.0;
      first = false;
     }
   atr *= 1.25;
   if(atr <= 0)
      return 0;
   double hi = -1e18;
   for(int k = L - 25; k < L; k++)
      hi = MathMax(hi, idx[k]);
   return (hi - idx[L - 1]) / atr;
  }

void BuildGauge()
  {
   g_gOk = false;
   if(!InpGaugeShow || g_cp < 0 || g_strong < 0 || g_weak < 0)
      return;
   g_gFad = FadFresh();
   for(int s = 0; s < 2; s++)
     {
      int c = (s == 0) ? g_strong : g_weak, camp = (s == 0) ? 1 : -1;
      g_gC[s] = c;
      g_gCamp[s] = camp;
      g_gWins[s] = g_wins[c];
      g_gHeld[s] = (camp > 0) ? (g_wins[c] >= 6) : (g_wins[c] <= 1);
      g_gSix[s] = (camp > 0) ? (g_wins[c] == 6) : (g_wins[c] == 1);
      g_gPull[s] = g_gFad ? 0 : CcyPull(c, camp);
      g_gDeep[s] = (g_gPull[s] > 1.5);
      g_gAgainst[s] = 0;
      if(!g_cvStale[c])
         g_gAgainst[s] = (camp > 0) ? g_cvDn[c] : g_cvUp[c];
      g_gZones[s] = (g_gAgainst[s] >= 3);
      g_gFin[s] = false;
      g_gTop[s] = false;
      if(g_gFad)
        {
         // pont : mêmes calculs, faits une seule fois par l'indicateur Devises
         g_gFin[s] = (FadGet(CCY[c], "fin") > 0);
         g_gTop[s] = (FadGet(CCY[c], "top") > 0);
         g_gPull[s] = FadGet(CCY[c], "pull");
         g_gDeep[s] = (g_gPull[s] > 1.5);
        }
      else
        {
         double y[], o[];
         if(CcyH1(c, camp, y, o))
           {
            g_gFin[s] = H1Div(y, o, true);
            g_gTop[s] = H1Div(y, o, false);
           }
        }
      int k = (g_gSix[s] ? 1 : 0) + (g_gDeep[s] ? 1 : 0) + (g_gZones[s] ? 1 : 0) + (g_gTop[s] ? 1 : 0);
      g_gSigns[s] = k;
      g_gRisk[s] = (k == 0) ? 8 : (k == 1 ? 20 : (k == 2 ? 26 : 30));
     }
   g_gOk = true;
  }

int DrawGauge(int y)
  {
   if(!InpGaugeShow || !g_gOk)
      return y;
   y = SectionTitle("gat", y, "CONTINUATION · RETOURNEMENT", g_gFad ? "chiffres de l'indicateur Devises · test 12 mois" : "calcul interne · test 12 mois");
   int xr = XL + (PW - 2 * XL) / 2 + 10;
   for(int s = 0; s < 2; s++)
     {
      int c = g_gC[s];
      string id = "ga" + IntegerToString(s);
      Text(id + "_c", XL, y, CCY[c] + (s == 0 ? " forte " : " faible ") + IntegerToString(g_gWins[s]) + "/7", s == 0 ? C_BULL : C_BEAR, FONT_BOLD, 9);
      Text(id + "_h1", XL + 150, y + 1, "CONTINUATION", C_T3, FONT_TXT, 7);
      Text(id + "_h2", xr, y + 1, "RETOURNEMENT (2 h)", C_T3, FONT_TXT, 7);
      y += 17;
      // continuation : fin de correction H1
      string ct = g_gFin[s] ? "Fin de correction H1 → 60 %" : "Fin de correction H1 : non";
      Text(id + "_ct", XL + 10, y, Fit(ct, FONT_TXT, 8, xr - XL - 20), g_gFin[s] ? C_BULL : C_T3, g_gFin[s] ? FONT_BOLD : FONT_TXT, 8);
      // retournement
      string rt;
      color rc;
      if(!g_gHeld[s])
        {
         rt = "Duel déjà hors camp : risque élevé";
         rc = C_BEAR;
        }
      else
        {
         rt = "Risque " + IntegerToString(g_gRisk[s]) + " %";
         rc = (g_gRisk[s] >= 26) ? C_BEAR : (g_gRisk[s] >= 20 ? C_WARN : C_BULL);
        }
      Text(id + "_rt", xr, y, rt, rc, FONT_BOLD, 8);
      y += 15;
      string sg = "";
      if(g_gSix[s])
         sg += IntegerToString(g_gWins[s]) + "/7 au lieu de " + (s == 0 ? "7/7" : "0/7");
      if(g_gDeep[s])
         sg += (sg != "" ? " · " : "") + "repli " + Num(g_gPull[s], 1) + " ATR";
      if(g_gZones[s])
         sg += (sg != "" ? " · " : "") + IntegerToString(g_gAgainst[s]) + " zones contre";
      if(g_gTop[s])
         sg += (sg != "" ? " · " : "") + "div. sommet H1";
      if(sg == "")
         sg = g_gHeld[s] ? "aucun signe (duel plein, zones pour, repli court)" : "";
      Text(id + "_sg", xr, y, Fit(sg, FONT_TXT, 7, PW - xr - XL), C_T2, FONT_TXT, 7);
      y += 18;
     }
   // continuation côté paire : la zone
   if(g_tnOk)
     {
      string zt;
      color zc;
      if(g_tnHas && g_tnIso)
        {
         zt = "Zone " + g_p[g_cp].name + " (" + g_tnLvl + ") : confluence ou divergence + paire seule à reculer (lecture)";
         zc = C_BULL;
        }
      else
        {
         zt = "Zone " + g_p[g_cp].name + " (" + g_tnLvl + ") : " + (g_tnHas ? "toute la famille recule" : "pas de confluence ni de divergence") + " (lecture)";
         zc = (g_tnChance >= 55) ? C_WARN : C_T3;
        }
      y += Wrap("ga_z", XL, y, zt, zc, FONT_BOLD, 8, PW - 2 * XL, 15, 2);
     }
   Text("ga_n", XL, y, "Le risque dit qu'il faut protéger, pas vendre : même à 30 %, le duel tient 7 fois sur 10.", C_T4, FONT_TXT, 7);
   return y + 20;
  }

void BuildAll()
  {
   BuildRules();
   BuildContext();
   AddFondContext();
   BuildSource();
   BuildVerdict();
   BuildConclusion();
   ConclusionSignal();
   BuildTrendline();
   BuildTrendLines();
   BuildPlan();
   BuildZone();
   if(g_needHeavy)
     {
      BuildGroup();
      BuildDecision();
      BuildAvance();
      BuildGauge();
      g_needHeavy = false;
     }
   BuildDepth();                        // léger : suit le prix en direct
   BuildTenue();
  }

//==================================================================
//  CALCUL COMPLET
//==================================================================
bool Analyze()
  {
   g_msg = "";
   if(g_cp < 0)
     {
      g_msg = "Paire du graphique introuvable parmi les 28.";
      return false;
     }
   if(!LoadPairs())
     {
      g_msg = "Chargement des 28 paires…";
      return false;
     }
   ComputeDuel();
   if(!g_duelReady)
     {
      g_msg = "Duel en attente des prix des 28 paires…";
      return false;
     }
   ComputeRankHistory();
   for(int k = 0; k < 4; k++)
      if(!LoadTf(k))
        {
         g_msg = "Chargement de l'historique " + TFN[k] + "…";
         return false;
        }
   BuildSisters();
   g_needHeavy = true;                  // nouvelle bougie M5 : on refait groupe, devises, profondeur
   BuildAll();
   DiffSnap();
   g_anS = g_strong;
   g_anW = g_weak;
   return true;
  }

//==================================================================
//  PANNEAU (objets mis en cache : on n'envoie au graphique que ce qui change)
//==================================================================
string   g_objName[];
int      g_objRX[], g_objRY[];
bool     g_objUsed[], g_objHidden[];
long     g_oI[];
string   g_oS[];
int      g_objN = 0;
bool     g_dirty = false;
CHashMap<string, int> g_objMap;
// v2.06 · ordre d'affichage : MT5 dessine les objets dans l'ordre où ils ont été CRÉÉS.
// Un fond (rectangle) qui apparaît pour la première fois après coup recouvrait des textes déjà créés
// (lignes vides dans « Stratégie des niveaux », barre rouge sur un titre…). Dans ce cas, on recrée tout dans l'ordre.
// v2.07 : la reconstruction ne se fait qu'une fois par NOUVEAU fond de la séance (la 2.06 recréait tout trop souvent :
// graphique saccadé). Les fonds sont recréés d'abord, les textes et boutons ensuite : un texte n'est plus jamais caché.
bool     g_passDone = false, g_zFix = false, g_zRebuild = false;
// v2.13 · onglet PIVOTS : le panneau Pivots s'affiche sous la barre « Paire », à la place du reste
int      g_apTab = 0;
int      g_apY = 78;
void     ApPublish();
string   ApGV(const string k) { return "FA_ap_" + k + "_" + IntegerToString((long)ChartID()); }
int      g_objType[];
#define OI_N 9
#define OS_N 2

int  DrawDetail(int y);
int  DrawConclusion(int y);
int  DrawEssential(int y);
int  DrawTenue(int y);
int  DrawGroup(int y);
int  DrawAvance(int y);
int  DrawDecision(int y);
int  DrawDepth(int y);
int  DrawGauge(int y);
int  DrawPlanBlock(int y);
void SetBgH(const int h);

int S(const int v) { return (int)MathRound(v * g_k); }
int F(const double pt) { return (int)MathMax(5, MathRound(pt * (InpPanelScale + g_scaleAdj) / 100.0)); }

int TW(const string txt, const string font, const int pt)
  {
   uint w = 0, h = 0;
   TextSetFont(font, -F(pt) * 10);
   TextGetSize(txt, w, h);
   return (int)MathCeil((double)w * g_dpiK / g_k);
  }

string Fit(string txt, const string font, const int pt, const int maxW)
  {
   if(TW(txt, font, pt) <= maxW)
      return txt;
   while(StringLen(txt) > 4 && TW(txt + "…", font, pt) > maxW)
      txt = StringSubstr(txt, 0, StringLen(txt) - 1);
   return txt + "…";
  }

int Reg(const string n, const ENUM_OBJECT type)
  {
   int i;
   if(g_objMap.TryGetValue(n, i))
      return i;
   i = g_objN++;
   ArrayResize(g_objName, g_objN, 256);
   ArrayResize(g_objRX, g_objN, 256);
   ArrayResize(g_objRY, g_objN, 256);
   ArrayResize(g_objUsed, g_objN, 256);
   ArrayResize(g_objHidden, g_objN, 256);
   ArrayResize(g_objType, g_objN, 256);
   g_objType[i] = (int)type;
   ArrayResize(g_oI, g_objN * OI_N, 256 * OI_N);
   ArrayResize(g_oS, g_objN * OS_N, 256 * OS_N);
   g_objName[i] = n;
   g_objUsed[i] = false;
   g_objHidden[i] = false;
   for(int k = 0; k < OI_N; k++)
      g_oI[i * OI_N + k] = LONG_MIN;
   for(int k = 0; k < OS_N; k++)
      g_oS[i * OS_N + k] = "\n#\t";
   g_objMap.Add(n, i);
   if(type == OBJ_RECTANGLE_LABEL && g_passDone && !g_zRebuild)
      g_zFix = true;
   if(ObjectFind(0, n) < 0)
      ObjectCreate(0, n, type, 0, 0, 0);
   ObjectSetInteger(0, n, OBJPROP_CORNER, CORNER_LEFT_UPPER);
   ObjectSetInteger(0, n, OBJPROP_SELECTABLE, false);
   ObjectSetInteger(0, n, OBJPROP_HIDDEN, true);
   ObjectSetInteger(0, n, OBJPROP_BACK, false);
   if(type == OBJ_RECTANGLE_LABEL)
     {
      ObjectSetInteger(0, n, OBJPROP_BORDER_TYPE, BORDER_FLAT);
      ObjectSetInteger(0, n, OBJPROP_WIDTH, 1);
     }
   g_dirty = true;
   return i;
  }

void SI(const int i, const int slot, const ENUM_OBJECT_PROPERTY_INTEGER p, const long v)
  {
   int k = i * OI_N + slot;
   if(g_oI[k] != v)
     {
      ObjectSetInteger(0, g_objName[i], p, v);
      g_oI[k] = v;
      g_dirty = true;
     }
  }

void SS(const int i, const int slot, const ENUM_OBJECT_PROPERTY_STRING p, const string v)
  {
   int k = i * OS_N + slot;
   if(g_oS[k] != v)
     {
      ObjectSetString(0, g_objName[i], p, v);
      g_oS[k] = v;
      g_dirty = true;
     }
  }

void Place(const int i, const int x, const int y)
  {
   g_objUsed[i] = true;
   g_objRX[i] = S(x);
   g_objRY[i] = S(y);
   SI(i, 0, OBJPROP_XDISTANCE, g_px + g_objRX[i]);
   SI(i, 1, OBJPROP_YDISTANCE, g_py + g_objRY[i]);
   if(g_objHidden[i])
     {
      ObjectSetInteger(0, g_objName[i], OBJPROP_TIMEFRAMES, OBJ_ALL_PERIODS);
      g_objHidden[i] = false;
      g_dirty = true;
     }
  }

void Rect(const string id, const int x, const int y, const int w, const int h, const color bg, const color bd)
  {
   int i = Reg(PFX + id, OBJ_RECTANGLE_LABEL);
   Place(i, x, y);
   SI(i, 2, OBJPROP_XSIZE, MathMax(1, S(w)));
   SI(i, 3, OBJPROP_YSIZE, MathMax(1, S(h)));
   SI(i, 4, OBJPROP_BGCOLOR, bg);
   SI(i, 5, OBJPROP_COLOR, bd);
  }

void TextOne(const string id, const int x, const int y, string txt, const color c, const string font, const int pt,
          const ENUM_ANCHOR_POINT anchor = ANCHOR_LEFT_UPPER)
  {
   int i = Reg(PFX + id, OBJ_LABEL);
   if(txt == "")
      txt = " ";
   Place(i, x, y);
   SI(i, 8, OBJPROP_ANCHOR, anchor);
   SS(i, 0, OBJPROP_TEXT, txt);
   SS(i, 1, OBJPROP_FONT, font);
   SI(i, 7, OBJPROP_FONTSIZE, F(pt));
   SI(i, 5, OBJPROP_COLOR, c);
  }

// v2.04 : MT5 coupe le texte d'une étiquette au-delà de 63 caractères.
// Un texte plus long est découpé (aux espaces) en morceaux posés bout à bout : il s'affiche en entier.
int SplitLong(const string txt, string &part[])
  {
   ArrayResize(part, 0);
   string rest = txt;
   int n = 0;
   while(StringLen(rest) > 60)
     {
      int cut = 60;
      for(int j = 60; j > 30; j--)
         if(StringGetCharacter(rest, j - 1) == ' ')
           {
            cut = j;
            break;
           }
      ArrayResize(part, n + 1);
      part[n] = StringSubstr(rest, 0, cut);
      n++;
      rest = StringSubstr(rest, cut);
     }
   ArrayResize(part, n + 1);
   part[n] = rest;
   return n + 1;
  }

void Text(const string id, const int x, const int y, string txt, const color c, const string font, const int pt,
          const ENUM_ANCHOR_POINT anchor = ANCHOR_LEFT_UPPER)
  {
   if(StringLen(txt) > 60 && (anchor == ANCHOR_LEFT_UPPER || anchor == ANCHOR_RIGHT_UPPER || anchor == ANCHOR_UPPER))
     {
      string part[];
      int np = SplitLong(txt, part);
      int xx = x;
      if(anchor == ANCHOR_RIGHT_UPPER)
         xx = x - TW(txt, font, pt);
      else if(anchor == ANCHOR_UPPER)
         xx = x - TW(txt, font, pt) / 2;
      for(int k = 0; k < np; k++)
        {
         TextOne((k == 0) ? id : id + "~" + IntegerToString(k), xx, y, part[k], c, font, pt, ANCHOR_LEFT_UPPER);
         xx += TW(part[k], font, pt);
        }
      return;
     }
   TextOne(id, x, y, txt, c, font, pt, anchor);
  }

void EditBox(const string id, const int x, const int y, const int w, const int h, const string txt)
  {
   int i = Reg(PFX + id, OBJ_EDIT);
   Place(i, x, y);
   SI(i, 2, OBJPROP_XSIZE, S(w));
   SI(i, 3, OBJPROP_YSIZE, S(h));
   SS(i, 0, OBJPROP_TEXT, txt);
   SS(i, 1, OBJPROP_FONT, FONT_NUM);
   SI(i, 7, OBJPROP_FONTSIZE, F(9));
   SI(i, 4, OBJPROP_BGCOLOR, C_CELL);
   SI(i, 5, OBJPROP_COLOR, C_T1);
   SI(i, 6, OBJPROP_BORDER_COLOR, C_LINE);
   SI(i, 8, OBJPROP_ALIGN, ALIGN_CENTER);
  }

void Btn(const string id, const int x, const int y, const int w, const int h, const string txt)
  {
   int i = Reg(PFX + id, OBJ_BUTTON);
   Place(i, x, y);
   SI(i, 2, OBJPROP_XSIZE, S(w));
   SI(i, 3, OBJPROP_YSIZE, S(h));
   SS(i, 0, OBJPROP_TEXT, txt);
   SS(i, 1, OBJPROP_FONT, FONT_TXT);
   SI(i, 7, OBJPROP_FONTSIZE, F(8));
   SI(i, 4, OBJPROP_BGCOLOR, C_CTL);
   SI(i, 5, OBJPROP_COLOR, C_T1);
   SI(i, 6, OBJPROP_BORDER_COLOR, C_LINE);
  }

// texte sur plusieurs lignes, coupé aux mots ; renvoie la hauteur utilisée
int Wrap(const string id, const int x, const int y, const string txt, const color c, const string font, const int pt,
         const int maxW, const int lh, const int maxLines = 3)
  {
   string words[];
   int nw = StringSplit(txt, ' ', words);
   string line = "";
   int k = 0;
   for(int i = 0; i < nw; i++)
     {
      string t = (line == "") ? words[i] : line + " " + words[i];
      if(TW(t, font, pt) > maxW && line != "" && k < maxLines - 1)
        {
         Text(id + IntegerToString(k), x, y + k * lh, line, c, font, pt);
         k++;
         line = words[i];
        }
      else
         line = t;
     }
   if(line != "")
     {
      Text(id + IntegerToString(k), x, y + k * lh, Fit(line, font, pt, maxW), c, font, pt);
      k++;
     }
   return k * lh;
  }

void BeginPass()
  {
   for(int i = 0; i < g_objN; i++)
      g_objUsed[i] = false;
  }

void EndPass()
  {
   for(int i = 0; i < g_objN; i++)
      if(!g_objUsed[i] && !g_objHidden[i])
        {
         ObjectSetInteger(0, g_objName[i], OBJPROP_TIMEFRAMES, OBJ_NO_PERIODS);
         g_objHidden[i] = true;
         g_dirty = true;
        }
   if(g_dirty)
      ChartRedraw();
   g_dirty = false;
  }

color RatioCol(const int t, const int a)
  {
   if(a <= 0)
      return C_T4;
   double r = (double)t / a;
   return (r >= 0.7) ? C_BULL : (r >= 0.5 ? C_WARN : C_BEAR);
  }
color PctCol(const double v) { return (v >= 70) ? C_BULL : (v >= 50 ? C_WARN : C_BEAR); }

int SectionTitle(const string id, const int y, const string t, const string sub = "")
  {
   Rect(id + "_ln", 0, y, PW, 1, C_LINE, C_LINE);
   Text(id, XL, y + 8, t, C_T2, FONT_BOLD, 8);
   if(sub != "")
      Text(id + "_s", XR, y + 9, sub, C_T3, FONT_TXT, 7, ANCHOR_RIGHT_UPPER);
   return y + 26;
  }

void DrawPanelCore();
void DeleteAll();

// recrée tous les objets connus : fonds d'abord (dans leur ordre), puis le reste ; les objets cachés le restent
void ZRebuild()
  {
   for(int i = 0; i < g_objN; i++)
      ObjectDelete(0, g_objName[i]);
   for(int pass = 0; pass < 2; pass++)
      for(int i = 0; i < g_objN; i++)
        {
         bool rect = (g_objType[i] == (int)OBJ_RECTANGLE_LABEL);
         if((pass == 0) != rect)
            continue;
         string n = g_objName[i];
         ObjectCreate(0, n, (ENUM_OBJECT)g_objType[i], 0, 0, 0);
         ObjectSetInteger(0, n, OBJPROP_CORNER, CORNER_LEFT_UPPER);
         ObjectSetInteger(0, n, OBJPROP_SELECTABLE, false);
         ObjectSetInteger(0, n, OBJPROP_HIDDEN, true);
         ObjectSetInteger(0, n, OBJPROP_BACK, false);
         if(rect)
           {
            ObjectSetInteger(0, n, OBJPROP_BORDER_TYPE, BORDER_FLAT);
            ObjectSetInteger(0, n, OBJPROP_WIDTH, 1);
           }
         if(g_objHidden[i])
            ObjectSetInteger(0, n, OBJPROP_TIMEFRAMES, OBJ_NO_PERIODS);
         for(int k = 0; k < OI_N; k++)
            g_oI[i * OI_N + k] = LONG_MIN;          // le prochain dessin renvoie toutes les propriétés
         for(int k = 0; k < OS_N; k++)
            g_oS[i * OS_N + k] = "\n#\t";
        }
   g_dirty = true;
  }

void DrawPanel()
  {
   DrawPanelCore();
   g_passDone = true;
   if(g_zFix)
     {
      g_zFix = false;
      g_zRebuild = true;
      ZRebuild();
      DrawPanelCore();
      g_zRebuild = false;
     }
  }

void DrawPanelCore()
  {
   BeginPass();
   int y = 0;
   Rect("bg", 0, 0, PW, 100, C_BG, C_LINE);
   // en-tête
   Rect("hd", 0, 0, PW, 46, C_HEAD, C_LINE);
   Text("brand", XL, 6, "FOREXAVERAGE · ANALYSTE", C_T2, FONT_BOLD, 7);
   string pn = (g_cp >= 0) ? g_p[g_cp].name : _Symbol;
   Text("pair", XL, 20, pn, C_T1, FONT_BOLD, 13);
   MqlDateTime b;
   TimeToStruct(ServerToBenin(TimeTradeServer()), b);
   string sub = StringFormat("%02d:%02d", b.hour, b.min);
   if(g_duelReady && g_cp >= 0)
      sub += " · " + g_gridTag + " · " + (g_dir > 0 ? "ACHAT ▲" : "VENTE ▼") + (g_lock != 0 ? " (fixé)" : "") + " · " + CCY[g_strong] + " " + IntegerToString(g_wins[g_strong]) + "/7 · "
             + CCY[g_weak] + " " + IntegerToString(g_wins[g_weak]) + "/7";
   int sx = XL + TW(pn, FONT_BOLD, 13) + 10;
   Text("sub", sx, 25, Fit(sub, FONT_TXT, 8, PW - 366 - sx), C_T2, FONT_TXT, 8);
   Btn("zn", PW - 360, 12, 56, 22, g_zonesOn ? "Zones ON" : "Zones");
   Btn("am", PW - 300, 12, 28, 22, "A-");
   Btn("ap", PW - 270, 12, 28, 22, "A+");
   Btn("full", PW - 240, 12, 58, 22, g_full ? "Essentiel" : "Tout");
   Btn("tl", PW - 176, 12, 54, 22, g_tlVisible ? "Lignes ON" : "Lignes");
   Btn("why", PW - 118, 12, 78, 22, g_detail ? "← Panneau" : "Pourquoi ?");
   Btn("min", PW - 34, 12, 22, 22, g_collapsed ? "+" : "–");
   y = 46;
   // v1.97 · barre « analyser une paire »
   Rect("pbar", 0, y, PW, 32, C_BG, C_LINE);
   Text("pk", XL, y + 8, "Paire", C_T2, FONT_TXT, 8);
   if(g_edPair == "")
      g_edPair = pn;
   EditBox("ped", XL + 40, y + 5, 86, 22, g_edPair);
   string sd = (g_sideSel > 0) ? "Achat ▲" : (g_sideSel < 0 ? "Vente ▼" : "Sens : duel");
   Btn("pside", XL + 132, y + 5, 86, 22, sd);
   Btn("pgo", XL + 224, y + 5, 76, 22, "Analyser");
   string st = (g_edMsg != "") ? g_edMsg : (g_lock != 0 ? "Sens fixé : " + (g_lock > 0 ? "ACHAT" : "VENTE") + " · ne suit plus le duel" : "Sens donné par le duel (change avec lui)");
   Text("pst", XL + 310, y + 8, Fit(st, FONT_TXT, 8, PW - XL - 412), g_edMsg != "" ? C_WARN : (g_lock != 0 ? C_WARN : C_T3), FONT_TXT, 8);
   Btn("ptab", PW - 96, y + 5, 86, 22, g_apTab == 1 ? "← Analyste" : "PIVOTS");
   y += 32;
   g_apY = y;
   ApPublish();
   if(g_apTab == 1)                        // v2.13 : onglet PIVOTS → l'Analyste s'arrête à la barre « Paire »
     {
      SetBgH(y);
      EndPass();
      return;
     }

   if(g_msg != "")
     {
      Text("msg", XL, y + 12, g_msg, C_T2, FONT_TXT, 9);
      y += 40;
      SetBgH(y);
      EndPass();
      return;
     }

   // verdict
   int vh = g_collapsed ? 64 : 112;
   if(g_veto)
      vh += 22;
   Rect("vbox", 0, y, PW, vh, g_vBg, g_vBd);
   Rect("vbar", 0, y, 4, vh, g_vCol, g_vCol);
   Text("vlab", XL + 4, y + 8, "VERDICT", C_T2, FONT_BOLD, 7);
   Text("vtit", XL + 4, y + 22, g_vTitle, g_vCol, FONT_BOLD, 15);
   Wrap("vln", XL + 4, y + 46, g_vLine, C_T1, FONT_TXT, 8, PW - 2 * XL - 8, 15, g_collapsed ? 1 : 2);
   if(!g_collapsed)
     {
      int by = y + 82;
      string cl = "Continuation " + Num(g_conv, 0) + " %", rl = "Retournement " + Num(100 - g_conv, 0) + " %";
      Text("cvl", XL + 4, by, cl, C_BULL, FONT_BOLD, 8);
      Text("cvm", PW / 2, by, "Conviction (règles classiques) · pas une probabilité", C_T3, FONT_TXT, 7, ANCHOR_UPPER);
      Text("cvr", XR, by, rl, C_BEAR, FONT_BOLD, 8, ANCHOR_RIGHT_UPPER);
      int bw = PW - 2 * XL - 4, gw = (int)MathRound(bw * g_conv / 100.0);
      Rect("cvbg", XL + 4, by + 16, bw, 6, C_CTL, C_CTL);
      Rect("cvg", XL + 4, by + 16, MathMax(1, gw), 6, C_BULL, C_BULL);
     }
   if(g_veto)
     {
      int sy = y + vh - 24;
      Rect("sig_bg", XL, sy, PW - 2 * XL, 20, C_BEAR_BG, C_BEAR_BD);
      Text("sig_t", XL + 8, sy + 3, Fit("! " + g_sigTxt, FONT_TXT, 8, PW - 2 * XL - 16), C_BEAR, FONT_TXT, 8);
     }
   y += vh;
   if(!g_detail)
      y = DrawDecision(y);
   if(g_collapsed)
     {
      y = DrawConclusion(y);
      SetBgH(y);
      EndPass();
      return;
     }

   if(g_detail)
     {
      y = DrawDetail(y);
      SetBgH(y);
      EndPass();
      return;
     }

   if(!g_full)
     {
      y = DrawEssential(y);
      y = DrawConclusion(y);
      SetBgH(y);
      EndPass();
      return;
     }

   // v2.01 · la vue « Tout » en 3 pages, pour qu'elle tienne à l'écran
   string tabs[3] = {"Lecture du marché", "Lignes et zone", "Devises et niveaux"};
   for(int k = 0; k < 3; k++)
      Btn("pg" + IntegerToString(k), XL + k * 150, y + 2, 144, 22, (g_page == k ? "· " + tabs[k] + " ·" : tabs[k]));
   y += 32;
   if(g_page == 0)
     {
   //---------------- 1 · CONTEXTE ----------------
   y = SectionTitle("xt", y, "1 · CONTEXTE");
   int x = XL;
   for(int c = 0; c < 7; c++)
     {
      bool on = (c == g_ctx);
      color cc = (c == 0 || c == 4) ? C_BULL : ((c == 1) ? C_WARN : ((c == 3 || c == 5) ? C_BEAR : C_T2));
      int w = TW(CTXN[c], on ? FONT_BOLD : FONT_TXT, 8) + 16;
      Rect("xc" + IntegerToString(c), x, y, w, 20, on ? C_CELL : C_BG, on ? cc : C_LINE);
      Text("xt" + IntegerToString(c), x + 8, y + 3, CTXN[c], on ? cc : C_T4, on ? FONT_BOLD : FONT_TXT, 8);
      x += w + 5;
     }
   y += 26;
   int pw = (PW - 2 * XL - 18) / 4;
   for(int k = 0; k < 4; k++)
     {
      int ph = g_phase[k];
      color pc = (ph <= 1) ? C_BULL : (ph == 2 ? C_WARN : C_BEAR);
      int px0 = XL + k * (pw + 6);
      Rect("xp" + IntegerToString(k), px0, y, pw, 32, C_CELL, C_LINE);
      Text("xpn" + IntegerToString(k), px0 + 7, y + 3, TFN[k], C_T3, FONT_TXT, 7);
      Text("xpv" + IntegerToString(k), px0 + 7, y + 15, PHN[ph], pc, FONT_BOLD, 8);
     }
   y += 38;
   y += Wrap("xw", XL, y, g_ctxWhy, C_T2, FONT_TXT, 8, PW - 2 * XL, 15, 3);
   y += 4;

   //---------------- 2 · SOURCE DU MOUVEMENT ----------------
   y = SectionTitle("st", y, "2 · D'OÙ VIENT LE MOUVEMENT", "sœurs sur 15 min");
   int half = (PW - 2 * XL - 16) / 2;
   for(int side = 0; side < 2; side++)
     {
      int cur = (side == 0) ? g_strong : g_weak;
      double v = (side == 0) ? g_srcS : g_srcW;
      int n = (side == 0) ? g_srcSn : g_srcWn;
      color vc = (n >= InpSisterMin) ? C_BULL : (n >= 3 ? C_WARN : C_BEAR);
      int srcX = XL + side * (half + 16);
      string id = "sr" + IntegerToString(side);
      Text(id + "_n", srcX, y, CCY[cur] + (side == 0 ? " pousse" : " cède"), C_T1, FONT_BOLD, 8);
      Text(id + "_v", srcX + half, y, SNum(v, 3) + " % · " + IntegerToString(n) + "/6 sœurs", vc, FONT_NUM, 8, ANCHOR_RIGHT_UPPER);
      Rect(id + "_g", srcX, y + 18, half, 6, C_CTL, C_CTL);
      Rect(id + "_f", srcX, y + 18, MathMax(1, half * n / 6), 6, vc, vc);
     }
   y += 30;
   y += Wrap("sl", XL, y, g_srcLine, C_T1, FONT_TXT, 8, PW - 2 * XL, 15, 2);
   y += 4;

   //---------------- 3 · CE QUI A CHANGÉ ----------------
   y = SectionTitle("chg", y, "3 · CE QUI A CHANGÉ DEPUIS LA DERNIÈRE BOUGIE");
   for(int i = 0; i < g_chgN; i++)
     {
      int dd = g_chgDir[i];
      Text("cga" + IntegerToString(i), XL, y - 1, dd > 0 ? "↑" : (dd < 0 ? "↓" : "="), dd > 0 ? C_BULL : (dd < 0 ? C_WARN : C_T2), FONT_BOLD, 10);
      Text("cgt" + IntegerToString(i), XL + 20, y, Fit(g_chgTxt[i], FONT_TXT, 8, PW - 2 * XL - 20), C_T1, FONT_TXT, 8);
      y += 17;
     }
   y += 4;

   //---------------- 4 · LES 5 GROUPES ----------------
   y = SectionTitle("gt", y, "4 · LES 5 GROUPES · RÈGLES VRAIES / POSÉES", "vrai = pousse vers la continuation");
   int cx[8];
   cx[0] = XL; cx[1] = 192; cx[2] = 252; cx[3] = 312; cx[4] = 372; cx[5] = 432; cx[6] = 488; cx[7] = 538;
   string hd[8] = {"Groupe","H4","H1","M15","M5","Jour","%","Poids"};
   for(int j = 0; j < 8; j++)
      Text("gh" + IntegerToString(j), cx[j], y, hd[j], C_T3, FONT_TXT, 7);
   y += 15;
   double W[5];
   W[0] = InpWTrend; W[1] = InpWMom; W[2] = InpWForce; W[3] = InpWCorr; W[4] = InpWLevel;
   for(int gI = 0; gI < 5; gI++)
     {
      string id = "g" + IntegerToString(gI);
      Rect(id + "_ln", XL, y, PW - 2 * XL, 1, C_LINE, C_LINE);
      Text(id + "_n", cx[0], y + 4, GRN[gI], C_T1, FONT_BOLD, 8);
      for(int k = 0; k < 5; k++)
        {
         int a = g_gA[gI][k], t = g_gT[gI][k];
         Text(id + "_" + IntegerToString(k), cx[k + 1], y + 4, a > 0 ? IntegerToString(t) + "/" + IntegerToString(a) : "·",
              RatioCol(t, a), FONT_NUM, 9);
        }
      Text(id + "_p", cx[6], y + 4, g_gHas[gI] ? Num(g_gPct[gI], 0) + " %" : "·", g_gHas[gI] ? PctCol(g_gPct[gI]) : C_T4, FONT_NUM, 9);
      Text(id + "_w", cx[7], y + 4, "×" + Num(W[gI], (W[gI] == MathFloor(W[gI])) ? 0 : 1), C_T3, FONT_NUM, 8);
      y += 22;
     }
   y += 6;

   //---------------- PAIRES SŒURS ----------------
   y = SectionTitle("ct", y, "PAIRES SŒURS TRADUITES (15 MIN)", "+ = la devise va dans notre sens");
   for(int row = 0; row < 2; row++)
     {
      int cur = (row == 0) ? g_strong : g_weak;
      string id = "cr" + IntegerToString(row);
      Text(id + "_n", XL, y + 4, CCY[cur] + (row == 0 ? " forte" : " faible"), row == 0 ? C_BULL : C_BEAR, FONT_BOLD, 9);
      Text(id + "_c", XL, y + 20, IntegerToString(g_wins[cur]) + "/7 au duel", C_T3, FONT_TXT, 7);
      int xx = 112, k = 0;
      for(int i = 0; i < g_sisN; i++)
        {
         if(g_sis[i].cur != cur)
            continue;
         string cid = id + "_" + IntegerToString(k);
         color bd = (g_sis[i].ev < 0) ? C_BEAR : (g_sis[i].ev > 0 ? C_BULL_BD : C_LINE);
         color bg = (g_sis[i].ev < 0) ? C_BEAR_BG : C_CELL;
         Rect(cid + "_b", xx, y, 72, 36, bg, bd);
         Text(cid + "_p", xx + 5, y + 3, g_p[g_sis[i].p].name + (g_sis[i].evLvl != "" ? " @" + g_sis[i].evLvl : ""), C_T2, FONT_TXT, 7);
         double v = g_sis[i].ch15;
         color vc = (v > 0.005) ? C_BULL : (v < -0.005 ? C_BEAR : C_T3);
         Text(cid + "_v", xx + 5, y + 18, SNum(v, 3) + " %", vc, FONT_NUM, 8);
         xx += 76;
         k++;
        }
      y += 42;
     }
   y += 2;

   //---------------- NIVEAUX ----------------
   y = SectionTitle("lt", y, "NIVEAUX ET PLACE");
   Text("lv1", XL, y, Fit(g_lvLine, FONT_NUM, 8, PW - 2 * XL), C_T1, FONT_NUM, 8);
   y += 16;
   if(g_fibLine != "")
     {
      Text("lv2", XL, y, Fit(g_fibLine, FONT_NUM, 8, PW - 2 * XL), C_T2, FONT_NUM, 8);
      y += 16;
     }
   y += 4;

     }
   if(g_page == 1)
     {
   //---------------- TRENDLINES DE TENDANCE ----------------
   if(InpTLTrend)
     {
      y = SectionTitle("trt", y, "TRENDLINES H1 / M15 · POUR OU CONTRE NOTRE IDÉE",
                       "pour " + IntegerToString(g_lnPro) + " · contre " + IntegerToString(g_lnCon) + (g_tlVisible ? "" : " · lignes cachées"));
      int shown = 0;
      for(int s = 0; s < 4; s++)
        {
         if(g_lnOk[s] == 0)
            continue;
         Text("trm" + IntegerToString(s), XL, y - 1, g_lnOk[s] > 0 ? "+" : "×", g_lnOk[s] > 0 ? C_BULL : C_BEAR, FONT_SYM, 9);
         Text("trx" + IntegerToString(s), XL + 18, y, Fit(g_lnTxt[s], FONT_TXT, 8, PW - 2 * XL - 18), C_T1, FONT_TXT, 8);
         y += 16;
         shown++;
        }
      if(shown == 0)
        {
         Text("trn", XL, y, "Pas assez de sommets et de creux confirmés pour tracer une ligne.", C_T3, FONT_TXT, 8);
         y += 16;
        }
      y += 4;
     }

   //---------------- MES LIGNES ----------------
   y = SectionTitle("myt", y, "MES LIGNES · TES CALCULS (HORS CONVICTION ET BACKTEST)",
                    g_myN > 0 ? "pour " + IntegerToString(g_myPro) + " · contre " + IntegerToString(g_myCon) : "");
   if(g_myN == 0)
     {
      Text("myn", XL, y, Fit("Trace une trendline avec l'outil de MT5, ou fais glisser une ligne de l'Analyste : elle apparaîtra ici.", FONT_TXT, 8, PW - 2 * XL), C_T3, FONT_TXT, 8);
      y += 16;
     }
   for(int q = 0; q < g_myN; q++)
     {
      Text("mym" + IntegerToString(q), XL, y - 1, g_myOk[q] > 0 ? "+" : "×", g_myOk[q] > 0 ? C_BULL : C_BEAR, FONT_SYM, 9);
      Text("myx" + IntegerToString(q), XL + 18, y, Fit(g_myTxt[q], FONT_TXT, 8, PW - 2 * XL - 18), C_T1, FONT_TXT, 8);
      y += 16;
     }
   y += 4;

   //---------------- ENTRÉE : TRENDLINE ----------------
   y = SectionTitle("tlt", y, "ENTRÉE · TRENDLINE DE LA CORRECTION (M5)");
   Text("tl1", XL, y, Fit(g_tlLine1, FONT_BOLD, 8, PW - 2 * XL), g_tlCol, FONT_BOLD, 8);
   y += 16;
   if(g_tlLine2 != "")
     {
      Text("tl2", XL, y, Fit(g_tlLine2, FONT_NUM, 8, PW - 2 * XL), C_T2, FONT_NUM, 8);
      y += 16;
     }
   y += 4;

   //---------------- ZONE DE CORRECTION ----------------
   if(InpZoneShow && g_zone1 != "")
     {
      y = SectionTitle("zt", y, "ZONE DE CORRECTION PROBABLE · MOMENTUM + DIVERGENCE");
      y += Wrap("zn1", XL, y, g_zone1, g_zoneCol, FONT_TXT, 8, PW - 2 * XL, 15, 2);
      if(g_zone2 != "")
         y += Wrap("zn2", XL, y, g_zone2, C_T1, FONT_NUM, 8, PW - 2 * XL, 15, 2);
      if(g_zone3 != "")
         y += Wrap("zn3", XL, y, g_zone3, C_T2, FONT_TXT, 8, PW - 2 * XL, 15, 2);
      y += 4;
     }

     }
   if(g_page == 2)
     {
   y = DrawAvance(y);
   y = DrawGauge(y);
   y = DrawDepth(y);
   y = DrawGroup(y);
   y = DrawTenue(y);
   y = DrawPlanBlock(y);
     }

   //---------------- 5 · CONCLUSION ----------------
   y = DrawConclusion(y);
   SetBgH(y);
   EndPass();
  }

int DrawTenue(int y)
  {
   //---------------- LECTURE DU NIVEAU ----------------
   if(InpTenueShow && g_ten[0] != "")
     {
      y = SectionTitle("lnt", y, "LECTURE DU NIVEAU · QUAND LE PRIX REVIENT DESSUS");
      for(int k = 0; k < 7; k++)
        {
         if(g_ten[k] == "")
            continue;
         if(!g_full && k >= 1 && k <= 3)
            continue;                      // essentiel : la statistique des paires suffit
         color c = C_T2;
         if(k == 0) c = C_T1;
         if(k == 1) c = (StringFind(g_ten[1], "seul") >= 0) ? C_T2 : C_BULL;
         if(k == 2) c = (StringFind(g_ten[2], "pas de") >= 0) ? C_T2 : C_BULL;
         if(k == 3) c = (StringFind(g_ten[3], "seule") >= 0) ? C_BULL : C_WARN;
         if(k == 4) c = g_tenueCol;
         Text("ln" + IntegerToString(k), XL, y, Fit(g_ten[k], k >= 1 && k <= 3 ? FONT_SYM : FONT_TXT, 8, PW - 2 * XL), c, k >= 1 && k <= 3 ? FONT_SYM : FONT_TXT, 8);
         y += (k == 3 || k == 0) ? 18 : 16;
        }
      y += 4;
     }

   return y;
  }

int DrawPlanBlock(int y)
  {
   //---------------- PLAN DE TRADE ----------------
   if(InpPlanShow && g_plan1 != "")
     {
      y = SectionTitle("plt", y, "PLAN DE TRADE · BUDGET ADR (OBSERVATION, AUCUN ORDRE)");
      Text("pl1", XL, y, Fit(g_plan1, FONT_NUM, 8, PW - 2 * XL), C_T1, FONT_NUM, 8);
      y += 16;
      y += Wrap("pl2", XL, y, g_plan2, C_T1, FONT_NUM, 8, PW - 2 * XL, 15, 2);
      y += Wrap("pl3", XL, y, g_plan3, g_planCol, FONT_TXT, 8, PW - 2 * XL, 15, 2);
      y += 4;
     }

   return y;
  }

// l'essentiel : le momentum en une ligne, d'où vient le mouvement, la lecture du niveau, le plan
int DrawEssential(int y)
  {
   y = DrawGauge(y);
   y = DrawDepth(y);
   y = DrawPlanBlock(y);
   return y;
  }

int DrawConclusion(int y)
  {
   y = SectionTitle("cc", y, "5 · CONCLUSION");
   string k4[4] = {"Dominant","Alternatif","Invalidation","Opportunité"};
   string v4[4];
   v4[0] = g_domT; v4[1] = g_altT; v4[2] = g_invT; v4[3] = g_oppT;
   color c4[4] = {C_BULL, C_BEAR, C_WARN, C_T2};
   if(g_vCode == 3 || g_vCode == 5)
     {
      c4[0] = C_BEAR;
      c4[1] = C_BULL;
     }
   for(int i = 0; i < 4; i++)
     {
      string lab = k4[i];
      if(i == 0 && g_domP >= 0)
         lab += " · " + Num(g_domP, 0) + " %";
      if(i == 1 && g_altP >= 0)
         lab += " · " + Num(g_altP, 0) + " %";
      Text("cck" + IntegerToString(i), XL, y, lab, c4[i], FONT_BOLD, 8);
      y += Wrap("ccv" + IntegerToString(i) + "_", XL + 128, y, v4[i], C_T1, FONT_TXT, 8, PW - 2 * XL - 128, 15, 2) + 3;
     }
   y += 4;
   Text("foot", XL, y, Fit("Conviction (règles classiques), pas une probabilité · mise à jour à chaque bougie M5 · pas un conseil financier.", FONT_TXT, 7, PW - 2 * XL), C_T3, FONT_TXT, 7);
   return y + 20;
  }

// détail : chaque règle, vraie (✔) ou fausse (✘), par UT
int DrawDetail(int y)
  {
   y = SectionTitle("dt", y, "POURQUOI ? · CHAQUE RÈGLE PAR UNITÉ DE TEMPS", "+ vrai · × faux · · sans objet");
   int cx0 = XL, cxs = 330, step = 42;
   string dh[5] = {"H4","H1","M15","M5","Jour"};
   for(int k = 0; k < 5; k++)
      Text("dh" + IntegerToString(k), cxs + k * step, y, dh[k], C_T3, FONT_TXT, 7);
   Text("dh5", XR, y, "%", C_T3, FONT_TXT, 7, ANCHOR_RIGHT_UPPER);
   y += 14;
   for(int gI = 0; gI < 5; gI++)
     {
      string gid = "dg" + IntegerToString(gI);
      Rect(gid + "_ln", XL, y, PW - 2 * XL, 1, C_LINE, C_LINE);
      Text(gid, cx0, y + 4, GRN[gI], C_T1, FONT_BOLD, 8);
      Text(gid + "_p", XR, y + 4, g_gHas[gI] ? Num(g_gPct[gI], 0) + " %" : "—", g_gHas[gI] ? PctCol(g_gPct[gI]) : C_T4, FONT_NUM, 8, ANCHOR_RIGHT_UPPER);
      y += 20;
      for(int i = 0; i < g_qN; i++)
        {
         if(g_q[i].grp != gI)
            continue;
         string rid = "dq" + IntegerToString(i);
         Text(rid + "_c", cx0, y, g_q[i].code, C_T3, FONT_NUM, 7);
         Text(rid + "_t", cx0 + 28, y, Fit(g_q[i].txt, FONT_TXT, 7, cxs - cx0 - 36), C_T2, FONT_TXT, 7);
         for(int k = 0; k < 5; k++)
           {
            int v = g_q[i].v[k];
            Text(rid + "_" + IntegerToString(k), cxs + k * step + 6, y, v == 1 ? "+" : (v == 0 ? "×" : "·"),
                 v == 1 ? C_BULL : (v == 0 ? C_BEAR : C_T4), FONT_SYM, 8);
           }
         y += 15;
        }
      y += 4;
     }
   string phs = "Phase du momentum : ";
   for(int k = 0; k < 4; k++)
      phs += TFN[k] + " " + PHN[g_phase[k]] + (k < 3 ? " · " : "");
   Text("dphase", XL, y + 2, Fit(phs, FONT_TXT, 7, PW - 2 * XL), C_T2, FONT_TXT, 7);
   y += 16;
   Text("dfoot", XL, y + 2, Fit("Le veto de corrélation passe avant les pourcentages · pas un conseil financier.", FONT_TXT, 7, PW - 2 * XL), C_T3, FONT_TXT, 7);
   return y + 22;
  }

void SetBgH(const int h)
  {
   int i;
   if(g_objMap.TryGetValue(PFX + "bg", i))
      SI(i, 3, OBJPROP_YSIZE, S(h));
  }

void DeleteAll()
  {
   g_passDone = false;                  // v2.07 : tout sera recréé dans l'ordre, pas besoin de reconstruction
   ObjectsDeleteAll(0, PFX);
   g_objMap.Clear();
   g_objN = 0;
   ArrayResize(g_objName, 0);
   ArrayResize(g_objRX, 0);
   ArrayResize(g_objRY, 0);
   ArrayResize(g_objUsed, 0);
   ArrayResize(g_objHidden, 0);
   ArrayResize(g_objType, 0);
   ArrayResize(g_oI, 0);
   ArrayResize(g_oS, 0);
  }

//==================================================================
//  DÉPLACEMENT DU PANNEAU (glisser l'en-tête)
//==================================================================
string PosGV(const string k) { return "FAA_pos_" + k + "_" + IntegerToString((long)ChartID()); }

void LoadPos()
  {
   g_px = InpPanelX;
   g_py = InpPanelY;
   if(GlobalVariableCheck(PosGV("x")) && GlobalVariableCheck(PosGV("y")))
     {
      g_px = (int)GlobalVariableGet(PosGV("x"));
      g_py = (int)GlobalVariableGet(PosGV("y"));
     }
   else if(GlobalVariableCheck("FAA_last_x") && GlobalVariableCheck("FAA_last_y"))
     {
      g_px = (int)GlobalVariableGet("FAA_last_x");   // v2.03 : nouveau graphique = dernière mise en page
      g_py = (int)GlobalVariableGet("FAA_last_y");
     }
  }

void ApPublish()
  {
   GlobalVariableSet(ApGV("tab"), g_apTab);
   GlobalVariableSet(ApGV("x"), g_px);
   GlobalVariableSet(ApGV("y"), g_py + S(g_apY));
   GlobalVariableSet(ApGV("t"), (double)TimeLocal());
  }

void SavePos()
  {
   ApPublish();                            // v2.13 : Pivots suit le panneau
   EventChartCustom(0, 7702, g_apTab, 0, "");
   GlobalVariableSet(PosGV("x"), g_px);
   GlobalVariableSet(PosGV("y"), g_py);
   GlobalVariableSet("FAA_last_x", g_px);
   GlobalVariableSet("FAA_last_y", g_py);
  }

void ClampPos()
  {
   int cw = (int)ChartGetInteger(0, CHART_WIDTH_IN_PIXELS), ch = (int)ChartGetInteger(0, CHART_HEIGHT_IN_PIXELS, 0);
   if(cw > 0)
      g_px = MathMax(0, MathMin(g_px, cw - S(120)));
   if(ch > 0)
      g_py = MathMax(0, MathMin(g_py, ch - S(30)));
  }

void MoveAll()
  {
   for(int i = 0; i < g_objN; i++)
     {
      SI(i, 0, OBJPROP_XDISTANCE, g_px + g_objRX[i]);
      SI(i, 1, OBJPROP_YDISTANCE, g_py + g_objRY[i]);
     }
   if(g_dirty)
      ChartRedraw();
   g_dirty = false;
  }

void OnMouse(const int mx, const int my, const uint flags)
  {
   bool left = (flags & 1) == 1;
   if(left && !g_prevLeft)
     {
      // on attrape l'en-tête, sauf la zone des deux boutons
      if(mx >= g_px && mx < g_px + S(PW - 306) && my >= g_py && my < g_py + S(46))
        {
         g_drag = true;
         g_dX = mx - g_px;
         g_dY = my - g_py;
         ChartSetInteger(0, CHART_MOUSE_SCROLL, false);
        }
     }
   if(g_drag && left)
     {
      g_px = mx - g_dX;
      g_py = my - g_dY;
      ClampPos();
      MoveAll();
     }
   if(g_drag && !left)
     {
      g_drag = false;
      ChartSetInteger(0, CHART_MOUSE_SCROLL, true);
      SavePos();
     }
   g_prevLeft = left;
  }

//==================================================================
//  ALERTES : une carte sur le graphique (différente de la fenêtre de Pivots)
//==================================================================
void TObj(const string n, const ENUM_OBJECT type)
  {
   if(ObjectFind(0, n) < 0)
      ObjectCreate(0, n, type, 0, 0, 0);
   ObjectSetInteger(0, n, OBJPROP_CORNER, CORNER_LEFT_UPPER);
   ObjectSetInteger(0, n, OBJPROP_SELECTABLE, false);
   ObjectSetInteger(0, n, OBJPROP_HIDDEN, true);
   ObjectSetInteger(0, n, OBJPROP_BACK, false);
  }

void TLabel(const string n, const int x, const int y, const string t, const color c, const string font, const int pt)
  {
   TObj(n, OBJ_LABEL);
   ObjectSetInteger(0, n, OBJPROP_XDISTANCE, x);
   ObjectSetInteger(0, n, OBJPROP_YDISTANCE, y);
   ObjectSetString(0, n, OBJPROP_TEXT, t == "" ? " " : t);
   ObjectSetString(0, n, OBJPROP_FONT, font);
   ObjectSetInteger(0, n, OBJPROP_FONTSIZE, F(pt));
   ObjectSetInteger(0, n, OBJPROP_COLOR, c);
  }

void ShowToast(const string head, const string title, const string line, const color col, const color bg, const color bd)
  {
   ObjectsDeleteAll(0, TPFX);
   int cw = (int)ChartGetInteger(0, CHART_WIDTH_IN_PIXELS);
   int w = S(420), x = MathMax(4, (cw - w) / 2), y = S(36);
   // ligne coupée en deux morceaux au plus
   string l1 = line, l2 = "";
   if(TW(line, FONT_TXT, 8) > 390)
     {
      string words[];
      int nw = StringSplit(line, ' ', words);
      l1 = "";
      int i = 0;
      for(; i < nw; i++)
        {
         string t = (l1 == "") ? words[i] : l1 + " " + words[i];
         if(TW(t, FONT_TXT, 8) > 390)
            break;
         l1 = t;
        }
      for(; i < nw; i++)
         l2 += (l2 == "" ? "" : " ") + words[i];
     }
   int h = S(l2 == "" ? 78 : 94);
   TObj(TPFX + "bg", OBJ_RECTANGLE_LABEL);
   ObjectSetInteger(0, TPFX + "bg", OBJPROP_XDISTANCE, x);
   ObjectSetInteger(0, TPFX + "bg", OBJPROP_YDISTANCE, y);
   ObjectSetInteger(0, TPFX + "bg", OBJPROP_XSIZE, w);
   ObjectSetInteger(0, TPFX + "bg", OBJPROP_YSIZE, h);
   ObjectSetInteger(0, TPFX + "bg", OBJPROP_BGCOLOR, bg);
   ObjectSetInteger(0, TPFX + "bg", OBJPROP_BORDER_TYPE, BORDER_FLAT);
   ObjectSetInteger(0, TPFX + "bg", OBJPROP_COLOR, bd);
   TObj(TPFX + "bar", OBJ_RECTANGLE_LABEL);
   ObjectSetInteger(0, TPFX + "bar", OBJPROP_XDISTANCE, x);
   ObjectSetInteger(0, TPFX + "bar", OBJPROP_YDISTANCE, y);
   ObjectSetInteger(0, TPFX + "bar", OBJPROP_XSIZE, S(5));
   ObjectSetInteger(0, TPFX + "bar", OBJPROP_YSIZE, h);
   ObjectSetInteger(0, TPFX + "bar", OBJPROP_BGCOLOR, col);
   ObjectSetInteger(0, TPFX + "bar", OBJPROP_BORDER_TYPE, BORDER_FLAT);
   ObjectSetInteger(0, TPFX + "bar", OBJPROP_COLOR, col);
   TLabel(TPFX + "h", x + S(16), y + S(8), head, C_T2, FONT_BOLD, 7);
   TLabel(TPFX + "t", x + S(16), y + S(22), title, col, FONT_BOLD, 12);
   TLabel(TPFX + "l1", x + S(16), y + S(46), l1, C_T1, FONT_TXT, 8);
   if(l2 != "")
      TLabel(TPFX + "l2", x + S(16), y + S(62), l2, C_T1, FONT_TXT, 8);
   TObj(TPFX + "ok", OBJ_BUTTON);
   ObjectSetInteger(0, TPFX + "ok", OBJPROP_XDISTANCE, x + w - S(44));
   ObjectSetInteger(0, TPFX + "ok", OBJPROP_YDISTANCE, y + S(8));
   ObjectSetInteger(0, TPFX + "ok", OBJPROP_XSIZE, S(36));
   ObjectSetInteger(0, TPFX + "ok", OBJPROP_YSIZE, S(20));
   ObjectSetString(0, TPFX + "ok", OBJPROP_TEXT, "OK");
   ObjectSetString(0, TPFX + "ok", OBJPROP_FONT, FONT_BOLD);
   ObjectSetInteger(0, TPFX + "ok", OBJPROP_FONTSIZE, F(8));
   ObjectSetInteger(0, TPFX + "ok", OBJPROP_BGCOLOR, C_CTL);
   ObjectSetInteger(0, TPFX + "ok", OBJPROP_COLOR, C_T1);
   ObjectSetInteger(0, TPFX + "ok", OBJPROP_BORDER_COLOR, C_LINE);
   ObjectSetInteger(0, TPFX + "ok", OBJPROP_STATE, false);
   g_toastT = TimeLocal();
   ChartRedraw();
  }

void CloseToast()
  {
   ObjectsDeleteAll(0, TPFX);
   g_toastT = 0;
   ChartRedraw();
  }

void CheckVerdictAlert()
  {
   if(!g_duelReady || g_msg != "" || g_cp < 0)
      return;
   string cur = g_vTitle + (g_veto ? " + SIGNAL" : "");
   if(g_shownV == "")                       // premier verdict : pas d'alerte
     {
      g_shownV = cur;
      g_shownVeto = g_veto;
      g_pendV = cur;
      return;
     }
   if(cur == g_shownV)
     {
      g_pendV = cur;
      return;
     }
   if(cur != g_pendV)
     {
      g_pendV = cur;
      g_pendSince = TimeLocal();
      return;
     }
   if(TimeLocal() - g_pendSince < InpAlertConfirm)
      return;
   // le nouveau verdict a tenu : on alerte
   string before = g_shownV;
   bool vetoOn = g_veto && !g_shownVeto, vetoOff = !g_veto && g_shownVeto;
   g_shownV = cur;
   g_shownVeto = g_veto;
   if(!InpAlertOn)
      return;
   MqlDateTime b;
   TimeToStruct(ServerToBenin(TimeTradeServer()), b);
   string head = StringFormat("FOREXAVERAGE · ANALYSTE · %s · %02d:%02d", g_p[g_cp].name, b.hour, b.min);
   string title, msg;
   if(vetoOn)
     {
      title = "SIGNAL CORRÉLATION · " + g_vTitle;
      msg = g_sigTxt;
     }
   else if(vetoOff)
     {
      title = "SIGNAL LEVÉ · " + g_vTitle;
      msg = g_vLine;
     }
   else
     {
      title = g_vTitle;
      StringReplace(before, " + SIGNAL", "");
      msg = "Avant : " + before + ". " + g_vLine;
     }
   ShowToast(head, title, msg, g_vCol, g_vBg == C_HEAD ? C_BG : g_vBg, g_vBd);
   string snd = vetoOn ? InpSoundVeto : InpSoundChange;
   if(snd != "")
      PlaySound(snd);
   Print("Analyste ", g_p[g_cp].name, " : ", title, " — ", msg);
   if(InpAlertPush)
      SendNotification("Analyste " + g_p[g_cp].name + " : " + title + ". " + msg);
  }

void CheckTLAlert()
  {
   if(!g_tlInit)
     {
      g_tlInit = true;
      g_tlAlertKey = g_tlValid ? g_tlKey : 0;   // pas d'alerte pour une cassure déjà passée au lancement
      return;
     }
   if(!g_tlValid || g_tlKey == g_tlAlertKey)
      return;
   g_tlAlertKey = g_tlKey;
   if(!InpTLAlert || !InpAlertOn)
      return;
   MqlDateTime b;
   TimeToStruct(ServerToBenin(TimeTradeServer()), b);
   string head = StringFormat("FOREXAVERAGE · ANALYSTE · %s · %02d:%02d", g_p[g_cp].name, b.hour, b.min);
   string title = "CASSURE DE TRENDLINE · " + string(g_dir > 0 ? "ACHAT" : "VENTE");
   ShowToast(head, title, g_tlLine2, C_BULL, C_BULL_BG, C_BULL_BD);
   if(InpSoundChange != "")
      PlaySound(InpSoundChange);
   Print("Analyste ", g_p[g_cp].name, " : ", title, " — ", g_tlLine2);
   if(InpAlertPush)
      SendNotification("Analyste " + g_p[g_cp].name + " : " + title + ". " + g_tlLine2);
  }

//==================================================================
//  CYCLE DE VIE
//==================================================================
void RunAll(const bool force)
  {
   datetime key = iTime(_Symbol, PERIOD_M5, 0);
   if(force || key != g_barKey || g_msg != "")
     {
      if(Analyze())
         g_barKey = key;
     }
   else if(g_cp >= 0 && g_duelReady)
     {
      // entre deux bougies : duel, niveaux du jour et verdict suivent le prix en direct
      ComputeDuel();
      if(g_duelReady && (g_strong != g_anS || g_weak != g_anW))
        {
         if(Analyze())                     // le camp a changé : on refait les paires sœurs
            g_barKey = iTime(_Symbol, PERIOD_M5, 0);
        }
      else if(g_duelReady)
         BuildAll();
     }
   if(!g_drag)
      DrawPanel();
   DecisionZones();                       // v2.08
   CheckVerdictAlert();
   if(g_msg == "" && g_duelReady)
     {
      CheckTLAlert();
      BuildMyLines();
     }
   if(g_toastT > 0 && InpToastSec > 0 && TimeLocal() - g_toastT >= InpToastSec)
      CloseToast();
  }

int OnInit()
  {
   if(GlobalVariableCheck("FAA_sca_" + IntegerToString((long)ChartID())))
      g_scaleAdj = (int)MathMax(-40, MathMin(60, GlobalVariableGet("FAA_sca_" + IntegerToString((long)ChartID()))));
   else if(GlobalVariableCheck("FAA_sca_last"))
      g_scaleAdj = (int)MathMax(-40, MathMin(60, GlobalVariableGet("FAA_sca_last")));
   g_k = MathMax(0.5, MathMin(2.0, (InpPanelScale + g_scaleAdj) / 100.0));
   int dpi = (int)TerminalInfoInteger(TERMINAL_SCREEN_DPI);
   g_dpiK = (InpTextFix > 0) ? InpTextFix / 100.0 : ((dpi > 96) ? dpi / 96.0 : 1.0);
   g_detail = InpStartDetail;
   g_full = InpStartFull;
   if(GlobalVariableCheck("FAA_page_" + IntegerToString((long)ChartID())))
      g_page = (int)MathMax(0, MathMin(2, GlobalVariableGet("FAA_page_" + IntegerToString((long)ChartID()))));
   g_PW = MathMax(580, MathMin(1000, InpPanelWidth));
   g_lock = GlobalVariableCheck(SideGV()) ? (int)GlobalVariableGet(SideGV()) : 0;
   g_sideSel = g_lock;
   g_edPair = "";
   g_edMsg = "";
   LoadPos();
   g_tlVisible = GlobalVariableCheck(TLGV()) ? (GlobalVariableGet(TLGV()) != 0) : InpTLShow;
   g_zonesOn = GlobalVariableCheck(ZGV()) ? (GlobalVariableGet(ZGV()) != 0) : true;
   if(GlobalVariableCheck("FAA_aptab_" + IntegerToString((long)ChartID())))
      g_apTab = (GlobalVariableGet("FAA_aptab_" + IntegerToString((long)ChartID())) > 0.5) ? 1 : 0;
   ChartSetInteger(0, CHART_EVENT_MOUSE_MOVE, true);
   ChartSetInteger(0, CHART_EVENT_OBJECT_CREATE, true);
   ChartSetInteger(0, CHART_EVENT_OBJECT_DELETE, true);
   BuildPairs();
   for(int p = 0; p < 28; p++)
      g_m5n[p] = 0;
   g_prev.ok = false;
   IndicatorSetString(INDICATOR_SHORTNAME, "ForexAverage Analyste");
   EventSetTimer(2);
   RunAll(true);
   return INIT_SUCCEEDED;
  }

void OnDeinit(const int reason)
  {
   EventKillTimer();
   if(g_drag)
      ChartSetInteger(0, CHART_MOUSE_SCROLL, true);
   DeleteAll();
   ObjectsDeleteAll(0, TPFX);
   TLClear();
   ZClear();
   ChartRedraw();
  }

// « Analyser » : la paire tapée (EURAUD, eur/aud, AUDEUR…) et le sens choisi
void DoAnalysePair()
  {
   string t = ObjectGetString(0, PFX + "ped", OBJPROP_TEXT);
   StringToUpper(t);
   StringReplace(t, "/", "");
   StringReplace(t, " ", "");
   StringReplace(t, "-", "");
   int idx = -1, side = g_sideSel;
   for(int i = 0; i < 28; i++)
     {
      if(!g_p[i].exists)
         continue;
      if(g_p[i].name == t)
         idx = i;
      else if(CCY[g_p[i].q] + CCY[g_p[i].b] == t)
        {
         idx = i;
         side = -side;                    // tapé à l'envers : AUDEUR achat = EURAUD vente
        }
     }
   if(idx < 0)
     {
      g_edMsg = "Paire inconnue : « " + t + " ». Tape par exemple EURAUD.";
      DrawPanel();
      ChartRedraw();
      return;
     }
   g_edMsg = "";
   g_edPair = g_p[idx].name;
   g_lock = side;
   GlobalVariableSet(SideGV(), side);
   if(g_p[idx].sym != _Symbol)
     {
      ChartSetSymbolPeriod(0, g_p[idx].sym, (ENUM_TIMEFRAMES)_Period);   // l'Analyste se recharge sur cette paire, le sens est mémorisé
      return;
     }
   RunAll(true);
   ChartRedraw();
  }

void OnTimer() { RunAll(false); }

int OnCalculate(const int rates_total, const int prev_calculated, const datetime &time[], const double &open[],
                const double &high[], const double &low[], const double &close[], const long &tick_volume[],
                const long &volume[], const int &spread[])
  {
   return rates_total;
  }

void OnChartEvent(const int id, const long &lparam, const double &dparam, const string &sparam)
  {
   if(id == CHARTEVENT_MOUSE_MOVE)
     {
      OnMouse((int)lparam, (int)dparam, (uint)StringToInteger(sparam));
      return;
     }
   if((id == CHARTEVENT_OBJECT_DRAG || id == CHARTEVENT_OBJECT_CHANGE) && StringFind(sparam, LPFX) == 0
      && (StringFind(sparam, LPFX + "tr") == 0 || StringFind(sparam, LPFX + "tl") == 0))
     {
      string nn = MPFX + IntegerToString((long)TimeLocal()) + "_" + IntegerToString(MathRand() % 1000);
      ObjectSetString(0, sparam, OBJPROP_NAME, nn);
      ObjectSetInteger(0, nn, OBJPROP_HIDDEN, false);
      ObjectSetInteger(0, nn, OBJPROP_SELECTED, false);
      ObjectSetString(0, nn, OBJPROP_TOOLTIP, "Ta ligne (ajustée) · comptée dans « Mes lignes »");
      BuildMyLines();
      DrawPanel();
      ChartRedraw();
      return;
     }
   if(id == CHARTEVENT_OBJECT_DELETE || id == CHARTEVENT_OBJECT_CREATE)
     {
      if(OurObject(sparam))
         return;
      if(g_duelReady && g_msg == "")
        {
         BuildMyLines();
         DrawPanel();
        }
      return;
     }
   if(id == CHARTEVENT_CHART_CHANGE)
     {
      ClampPos();
      MoveAll();
      return;
     }
   if(id == CHARTEVENT_OBJECT_ENDEDIT && sparam == PFX + "ped")
     {
      DoAnalysePair();                    // Entrée dans la case = Analyser
      return;
     }
   if(id != CHARTEVENT_OBJECT_CLICK)
      return;
   if(sparam == PFX + "pside")
     {
      g_sideSel = (g_sideSel == 0) ? 1 : (g_sideSel > 0 ? -1 : 0);
      ObjectSetInteger(0, sparam, OBJPROP_STATE, false);
      DrawPanel();
      ChartRedraw();
      return;
     }
   if(sparam == PFX + "pgo")
     {
      ObjectSetInteger(0, sparam, OBJPROP_STATE, false);
      DoAnalysePair();
      return;
     }
   if(sparam == TPFX + "ok")
     {
      CloseToast();
      return;
     }
   if(sparam == PFX + "zn")                // v2.08 : zones de décision affichées / masquées
     {
      g_zonesOn = !g_zonesOn;
      GlobalVariableSet(ZGV(), g_zonesOn ? 1 : 0);
      ObjectSetInteger(0, sparam, OBJPROP_STATE, false);
      DecisionZones();
      DrawPanel();
      ChartRedraw();
      return;
     }
   if(sparam == PFX + "tl")
     {
      g_tlVisible = !g_tlVisible;
      GlobalVariableSet(TLGV(), g_tlVisible ? 1 : 0);
      ObjectSetInteger(0, sparam, OBJPROP_STATE, false);
      if(!g_tlVisible)
         TLClear();
      else if(g_duelReady && g_msg == "")
        {
         BuildTrendline();
         BuildTrendLines();
         BuildPlan();
         BuildZone();
         BuildGroup();
         BuildDecision();
         BuildAvance();
         BuildTenue();
        }
      DrawPanel();
      ChartRedraw();
      return;
     }
   if(StringFind(sparam, PFX + "pg") == 0)
     {
      g_page = (int)StringToInteger(StringSubstr(sparam, StringLen(PFX + "pg")));
      GlobalVariableSet("FAA_page_" + IntegerToString((long)ChartID()), g_page);
      ObjectSetInteger(0, sparam, OBJPROP_STATE, false);
      DrawPanel();
      ChartRedraw();
      return;
     }
   if(sparam == PFX + "am" || sparam == PFX + "ap")
     {
      g_scaleAdj = (int)MathMax(-40, MathMin(60, g_scaleAdj + (sparam == PFX + "ap" ? 10 : -10)));
      GlobalVariableSet("FAA_sca_" + IntegerToString((long)ChartID()), g_scaleAdj);
      GlobalVariableSet("FAA_sca_last", g_scaleAdj);
      g_k = MathMax(0.5, MathMin(2.0, (InpPanelScale + g_scaleAdj) / 100.0));
      ObjectSetInteger(0, sparam, OBJPROP_STATE, false);
      DrawPanel();
      ChartRedraw();
      return;
     }
   if(sparam == PFX + "full")
     {
      g_full = !g_full;
      g_detail = false;
      ObjectSetInteger(0, sparam, OBJPROP_STATE, false);
      DrawPanel();
      return;
     }
   if(sparam == PFX + "ptab")               // v2.13 : onglet PIVOTS / retour à l'Analyste
     {
      ObjectSetInteger(0, sparam, OBJPROP_STATE, false);
      g_apTab = (g_apTab == 1) ? 0 : 1;
      GlobalVariableSet("FAA_aptab_" + IntegerToString((long)ChartID()), g_apTab);
      DrawPanel();
      EventChartCustom(0, 7702, g_apTab, 0, "");
      ChartRedraw();
      return;
     }
   if(sparam == PFX + "why")
     {
      g_detail = !g_detail;
      ObjectSetInteger(0, sparam, OBJPROP_STATE, false);
      DrawPanel();
     }
   else if(sparam == PFX + "min")
     {
      g_collapsed = !g_collapsed;
      ObjectSetInteger(0, sparam, OBJPROP_STATE, false);
      DrawPanel();
     }
  }
//+------------------------------------------------------------------+
