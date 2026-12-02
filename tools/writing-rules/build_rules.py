#!/usr/bin/env python3
"""Writes assets/keyboard/writing-rules.json, the data behind Writing check.

    python3 tools/writing-rules/build_rules.py           # write
    python3 tools/writing-rules/build_rules.py --check   # fail if the file is stale

Both apps read the JSON: the kinds of suggestion and their messages, the word
tables, the rules (see WritingRule.kt for the pattern language) and the tone
lexicon. Edit the tables here, never the JSON.
"""

import json, sys
from pathlib import Path

KINDS = {
  # correctness
  "spelling":        ("correctness", "Spelling", True, "“{original}” looks misspelled. Did you mean “{replacement}”?"),
  "apostrophe":      ("correctness", "Missing apostrophe", True, "“{replacement}” needs an apostrophe."),
  "capitalization":  ("correctness", "Capitalization", True, "Use “{replacement}” here."),
  "punctuation":     ("correctness", "Punctuation", True, "Use “{replacement}” instead of “{original}”."),
  "repeated_word":   ("correctness", "Repeated word", True, "You typed “{original}” twice."),
  "confused_words":  ("correctness", "Commonly confused words", False, "“{original}” and “{replacement}” are easy to mix up. “{replacement}” fits here."),
  "agreement":       ("correctness", "Subject–verb agreement", False, "Make the verb agree with its subject: use “{replacement}”."),
  "verb_form":       ("correctness", "Verb form", False, "Use “{replacement}” here; “{original}” is the wrong form of the verb."),
  "article":         ("correctness", "Article", False, "“{replacement}” fits here better than “{original}”."),
  "missing_word":    ("correctness", "Missing word", False, "It looks like “{replacement}” is missing here."),
  "extra_word":      ("correctness", "Unnecessary word", False, "“{original}” isn't needed here."),
  "pronoun":         ("correctness", "Pronoun", False, "Use “{replacement}” here."),
  "preposition":     ("correctness", "Preposition", False, "“{replacement}” is the usual preposition here."),
  "noun_number":     ("correctness", "Singular or plural", False, "Use “{replacement}” to match the rest of the sentence."),
  "double_negative": ("correctness", "Double negative", False, "Two negatives cancel each other out. Use “{replacement}”."),
  "comparison":      ("correctness", "Comparison", False, "“{result}” already compares, so “{1}” isn't needed."),
  "word_choice":     ("correctness", "Word choice", False, "“{replacement}” may be the word you meant."),
  "comma":           ("correctness", "Missing comma", False, "Add a comma after “{1}”."),
  "word_order":      ("correctness", "Word order", False, "Put the words in this order: “{replacement}”."),
  # The iOS Writing check screen's two Apple checkers (AppleProofreading.swift).
  "system_grammar":  ("correctness", "Grammar", False, "{reason}"),
  "deep_check":      ("correctness", "Deep check", False, "{reason}"),
  # clarity
  "wordiness":       ("clarity", "Wordy phrase", False, "“{result}” says the same thing in fewer words."),
  "redundancy":      ("clarity", "Redundant phrase", False, "“{match}” repeats itself; “{result}” is enough."),
  "passive_voice":   ("clarity", "Passive voice", False, "This is in the passive voice. Saying who does what can make it clearer."),
  "long_sentence":   ("clarity", "Long sentence", False, "This sentence has {count} words. Splitting it can make it easier to read."),
  # engagement
  "intensifier":     ("engagement", "Weak intensifier", False, "“{result}” is stronger than “{match}”."),
  "overused_word":   ("engagement", "Repetitive word", False, "You've used “{word}” {count} times here. A different word could keep it fresh."),
  # delivery
  "hedging":         ("delivery", "Hedging", False, "“{result}” sounds more confident."),
}

# Kind-specific messages the classifier chooses between. Placeholders:
# {original} {replacement} {previous} {next} {subject}.
MESSAGES = {
  "article.a_to_an": "Use “an” before a word that starts with a vowel sound, like “{next}”.",
  "article.an_to_a": "Use “a” before a word that starts with a consonant sound, like “{next}”.",
  "article.missing": "It looks like “{replacement}” is missing before “{next}”.",
  "article.extra": "“{original}” isn't needed before “{next}”.",
  "agreement.subject": "“{replacement}” agrees with “{subject}”.",
  "capitalization.i": "Always capitalize “I”.",
  "capitalization.start": "Start a sentence with a capital letter.",
  "punctuation.add_comma": "Add a comma here.",
  "punctuation.add_question": "This reads like a question, so end it with a question mark.",
  "punctuation.add_period": "End the sentence with a full stop.",
  "punctuation.add_other": "Add “{replacement}” here.",
  "punctuation.remove": "Remove the extra “{original}”.",
  "punctuation.comma_splice": "These are two sentences joined by a comma. End the first with a full stop: “{replacement}”.",
  "punctuation.run_on": "These are two sentences run together. End the first with a full stop: “{replacement}”.",
  "punctuation.space_before": "Remove the space before the comma.",
  "pronoun.subject": "Use the subject form “{replacement}” here.",
  "pronoun.object": "Use the object form “{replacement}” here.",
  "wordiness.remove": "You can drop “{original}” without changing the meaning.",
  "redundancy.remove": "“{original}” is already implied, so you can drop it.",
  "verb_form.do": "After “{1}”, use the base form “{replacement}”.",
  "verb_form.modal_not": "After “{1} not”, use “{replacement}”.",
  "hedging.remove": "Dropping “{original}” sounds more confident.",
  "missing_word.verb": "A verb seems to be missing: add “{replacement}”.",
  "extra_word.remove": "“{original}” isn't needed here.",
  "verb_form.after": "After “{previous}”, use “{replacement}”.",
  "confused_words.gloss": "“{replacement}” {replacement_gloss}; “{original}” {original_gloss}.",
  "capitalization.proper": "Days, months, holidays, places, languages and nationalities take a capital: “{replacement}”.",
  "noun_number.uncountable": "“{replacement}” has no plural, so “{original}” isn't used.",
  "comma.introductory": "Add a comma after an opening word like “{1}”.",
}

GLOSSES = {
  "their": "means belonging to them", "there": "refers to a place or starts a sentence like “there is”",
  "they're": "means “they are”", "its": "means belonging to it", "it's": "means “it is” or “it has”",
  "your": "means belonging to you", "you're": "means “you are”", "whose": "means belonging to whom",
  "who's": "means “who is” or “who has”", "then": "is about time or order", "than": "compares two things",
  "to": "is a preposition or starts a verb, as in “to go”", "too": "means “also” or “more than enough”",
  "two": "is the number 2", "lose": "means to misplace or fail to win", "loose": "means not tight",
  "affect": "is usually the verb", "effect": "is usually the noun", "accept": "means to receive or agree",
  "except": "means “apart from”", "of": "is a preposition", "have": "is the verb in “could have”, “should have” and “would have”",
  "were": "is the past of “are”", "we're": "means “we are”", "where": "asks about or names a place",
  "here": "means in this place", "hear": "means to listen", "know": "means to be aware of", "no": "is the opposite of yes",
  "new": "means not old", "knew": "is the past of “know”", "right": "means correct or the opposite of left",
  "write": "means to put words down", "whole": "means entire", "hole": "is an opening or a gap",
  "weather": "is rain, sun and wind", "whether": "introduces a choice, like “if”", "passed": "is the past of “pass”",
  "past": "means earlier or beyond", "by": "means near or through", "buy": "means to purchase", "bye": "is goodbye",
  "fewer": "is for things you can count", "less": "is for amounts you can't count",
  "lie": "means to recline or to say something untrue", "lay": "means to put something down",
  "lying": "means reclining or saying something untrue", "laying": "means putting something down",
  "a": "goes before a consonant sound", "an": "goes before a vowel sound", "the": "points to something specific",
  "me": "is the object form", "i": "is the subject form", "him": "is the object form", "he": "is the subject form",
  "her": "is the object form", "she": "is the subject form", "them": "is the object form", "they": "is the subject form",
  "us": "is the object form", "we": "is the subject form", "who": "is the subject form", "whom": "is the object form",
  "principal": "means main or the head of a school", "principle": "is a rule or belief",
  "stationary": "means not moving", "stationery": "is writing paper", "compliment": "is praise",
  "complement": "completes or goes well with something", "advice": "is the noun", "advise": "is the verb",
  "breath": "is the noun", "breathe": "is the verb", "choose": "is the present", "chose": "is the past",
  "quiet": "means silent", "quite": "means fairly or completely", "desert": "is a dry place or means to abandon",
  "dessert": "is the sweet course", "piece": "is a part", "peace": "is calm or the absence of war",
  "brake": "slows a car", "break": "means to split or a pause", "threw": "is the past of “throw”",
  "through": "means from one side to the other", "thorough": "means careful and complete",
  "allowed": "means permitted", "aloud": "means out loud", "wear": "is for clothes", "ware": "is goods",
  "ensure": "means make certain", "insure": "means take out insurance",
}

CONFUSION_SETS = [
  ["their","there","they're"],["its","it's"],["your","you're"],["whose","who's"],["then","than"],
  ["to","too","two"],["lose","loose"],["affect","effect"],["accept","except"],["of","have"],
  ["were","we're","where"],["here","hear"],["know","no"],["new","knew"],["right","write"],["whole","hole"],
  ["weather","whether"],["passed","past"],["by","buy","bye"],["fewer","less"],["lie","lay"],["lying","laying"],
  ["principal","principle"],["stationary","stationery"],["compliment","complement"],["advice","advise"],
  ["breath","breathe"],["choose","chose"],["quiet","quite"],["desert","dessert"],["piece","peace"],
  ["brake","break"],["threw","through","thorough"],["allowed","aloud"],["ensure","insure"],
]

PRONOUNS = {
  "subject": ["i","you","he","she","it","we","they","who"],
  "object": ["me","you","him","her","it","us","them","whom"],
}

# base, past, participle (third person and -ing derived unless given)
IRREGULAR = [
 ("be","was","been","is","being"),("have","had","had","has",None),("do","did","done","does",None),
 ("go","went","gone","goes",None),("say","said","said",None,None),("make","made","made",None,None),
 ("get","got","gotten",None,"getting"),("know","knew","known",None,None),("think","thought","thought",None,None),
 ("take","took","taken",None,None),("see","saw","seen",None,"seeing"),("come","came","come",None,None),
 ("give","gave","given",None,None),("find","found","found",None,None),("tell","told","told",None,None),
 ("become","became","become",None,None),("leave","left","left",None,None),("feel","felt","felt",None,None),
 ("bring","brought","brought",None,None),("begin","began","begun",None,"beginning"),("keep","kept","kept",None,None),
 ("hold","held","held",None,None),("write","wrote","written",None,None),("stand","stood","stood",None,None),
 ("hear","heard","heard",None,None),("let","let","let",None,"letting"),("mean","meant","meant",None,None),
 ("set","set","set",None,"setting"),("meet","met","met",None,None),("run","ran","run",None,"running"),
 ("pay","paid","paid",None,None),("sit","sat","sat",None,"sitting"),("speak","spoke","spoken",None,None),
 ("lie","lay","lain","lies","lying"),("lead","led","led",None,None),("read","read","read",None,None),
 ("grow","grew","grown",None,None),("lose","lost","lost",None,None),("fall","fell","fallen",None,None),
 ("send","sent","sent",None,None),("build","built","built",None,None),("understand","understood","understood",None,None),
 ("draw","drew","drawn",None,None),("break","broke","broken",None,None),("spend","spent","spent",None,None),
 ("cut","cut","cut",None,"cutting"),("rise","rose","risen",None,None),("drive","drove","driven",None,None),
 ("buy","bought","bought",None,None),("wear","wore","worn",None,None),("choose","chose","chosen",None,None),
 ("seek","sought","sought",None,None),("throw","threw","thrown",None,None),("catch","caught","caught","catches",None),
 ("deal","dealt","dealt",None,None),("win","won","won",None,"winning"),("forget","forgot","forgotten",None,"forgetting"),
 ("lay","laid","laid",None,None),("sell","sold","sold",None,None),("fight","fought","fought",None,None),
 ("eat","ate","eaten",None,None),("teach","taught","taught","teaches",None),("sing","sang","sung",None,None),
 ("swim","swam","swum",None,"swimming"),("drink","drank","drunk",None,None),("fly","flew","flown","flies",None),
 ("hide","hid","hidden",None,None),("ride","rode","ridden",None,None),("shake","shook","shaken",None,None),
 ("steal","stole","stolen",None,None),("freeze","froze","frozen",None,None),("blow","blew","blown",None,None),
 ("ring","rang","rung",None,None),("sink","sank","sunk",None,None),("shrink","shrank","shrunk",None,None),
 ("show","showed","shown",None,None),("sleep","slept","slept",None,None),("put","put","put",None,"putting"),
 ("hit","hit","hit",None,"hitting"),("hurt","hurt","hurt",None,None),("cost","cost","cost",None,None),
 ("shut","shut","shut",None,"shutting"),("quit","quit","quit",None,"quitting"),("feed","fed","fed",None,None),
 ("bite","bit","bitten",None,None),("dig","dug","dug",None,"digging"),("hang","hung","hung",None,None),
 ("light","lit","lit",None,None),("shoot","shot","shot",None,None),("spin","spun","spun",None,"spinning"),
 ("stick","stuck","stuck",None,None),("strike","struck","struck",None,None),("swing","swung","swung",None,None),
 ("tear","tore","torn",None,None),("wake","woke","woken",None,None),("bend","bent","bent",None,None),
 ("lend","lent","lent",None,None),("bet","bet","bet",None,"betting"),("bear","bore","born",None,None),
 ("beat","beat","beaten",None,None),("bleed","bled","bled",None,None),("breed","bred","bred",None,None),
 ("flee","fled","fled",None,"fleeing"),("forgive","forgave","forgiven",None,None),("mistake","mistook","mistaken",None,None),
 ("overcome","overcame","overcome",None,None),("prove","proved","proven",None,None),("shine","shone","shone",None,None),
 ("slide","slid","slid",None,None),("split","split","split",None,"splitting"),("spread","spread","spread",None,None),
 ("sweep","swept","swept",None,None),("undo","undid","undone","undoes",None),("upset","upset","upset",None,"upsetting"),
 ("weep","wept","wept",None,None),("withdraw","withdrew","withdrawn",None,None),("arise","arose","arisen",None,None),
 ("awake","awoke","awoken",None,None),("forbid","forbade","forbidden",None,"forbidding"),("smell","smelled","smelled",None,None),
]

# Regular verbs whose forms the engine derives (+s, +ed, +ing). Irregular
# ones are listed above and are verbs too.
VERBS = """
accept add admire admit advise afford agree allow announce answer appear apply appreciate argue arrange arrive ask
attach attack attempt attend avoid bake balance ban belong blame boil book borrow bother bounce brush burn call
calm cancel care carry change charge chase chat check cheer chew clean clear click climb close coach collect comb
compare compete complain complete concern confess confirm connect consider contain continue cook copy correct cough
count cover crash crawl create cross cry dance decide declare delay deliver depend describe deserve destroy develop
die disagree disappear discover dislike divide doubt drag dream dress drop dry earn edit embarrass employ empty
encourage end enjoy enter escape excite excuse exist expect explain explore fail fetch fill finish fix float flow
fold follow force form gather glue grab greet guess guide hand handle happen hate head heat help hope hug hunt hurry
identify ignore imagine improve include increase inform inspect intend introduce invent invite iron join joke judge
jump kick kill kiss knock label land last laugh learn like listen live load lock look love manage mark marry match
matter measure melt mention mind miss mix move need notice obey offer open order own pack paint park pass pause
perform pick place plan plant play please point pour practice prefer prepare present pretend prevent print produce
promise protect provide pull pump punch push question race rain reach realize receive recognize record reduce refuse
regret relax release remain remember remind remove repair repeat replace reply report request rescue respect rest
return reveal rinse risk rob rub rush save scare scream search serve settle share shave shop shout sign skip smile
smoke snow solve sound spell spill spoil start stay step stop store study succeed suffer suggest supply support
suppose surprise surround suspect talk taste tease thank tick tie touch tour trade train transfer travel treat trust
try turn type unite unlock use vanish visit wait walk want warn wash waste watch wave welcome wish wonder work worry
wrap yell
""".split()

INTENSIFIED = [
  ("good","great"),("bad","terrible"),("big","huge"),("small","tiny"),("happy","delighted"),("sad","heartbroken"),
  ("tired","exhausted"),("important","crucial"),("hungry","starving"),("cold","freezing"),("hot","scorching"),
  ("scared","terrified"),("angry","furious"),("beautiful","gorgeous"),("quickly","rapidly"),("clean","spotless"),
  ("dirty","filthy"),("smart","brilliant"),("funny","hilarious"),("interesting","fascinating"),("boring","tedious"),
  ("loud","deafening"),("large","enormous"),("clear","obvious"),("sure","certain"),("excited","thrilled"),
  ("surprised","astonished"),("rich","wealthy"),("busy","swamped"),("easy","effortless"),("pretty","stunning"),
  ("ugly","hideous"),("worried","anxious"),("old","ancient"),("fast","rapid"),("simple","basic"),("careful","cautious"),
  ("wet","soaked"),("thin","slender"),("strong","powerful"),("weak","feeble"),("bright","dazzling"),("dark","pitch-black"),
]

WORDY = [
  ("in order to","to"),("in order for","for"),("due to the fact that","because"),("owing to the fact that","because"),
  ("in light of the fact that","because"),("on account of the fact that","because"),("despite the fact that","although"),
  ("in spite of the fact that","although"),("regardless of the fact that","although"),("at this point in time","now"),
  ("at the present time","now"),("at this moment in time","now"),("in this day and age","today"),("in the event that","if"),
  ("in the near future","soon"),("a large number of","many"),("a great number of","many"),("a small number of","a few"),
  ("the majority of","most"),("a majority of","most"),("with regard to","about"),("with regards to","about"),
  ("in regard to","about"),("with respect to","about"),("in reference to","about"),("in relation to","about"),
  ("prior to","before"),("subsequent to","after"),("in close proximity to","near"),("has the ability to","can"),
  ("have the ability to","can"),("is able to","can"),("are able to","can"),("make a decision","decide"),
  ("made a decision","decided"),("come to a conclusion","conclude"),("came to a conclusion","concluded"),
  ("give consideration to","consider"),("take into consideration","consider"),("make an attempt to","try to"),
  ("made an attempt to","tried to"),("for the purpose of","for"),("until such time as","until"),("on a daily basis","daily"),
  ("on a weekly basis","weekly"),("on a monthly basis","monthly"),("on a regular basis","regularly"),
  ("in a timely manner","promptly"),("at all times","always"),("the reason why is because","because"),
  ("the reason is because","because"),("as a matter of fact","in fact"),("it is important to note that",""),
  ("it should be noted that",""),("it goes without saying that",""),("needless to say",""),("all of a sudden","suddenly"),
  ("in the process of",""),("in an effort to","to"),("so as to","to"),("in the amount of","for"),("a sufficient number of","enough"),
  ("each and every","every"),("first and foremost","first"),("any and all","all"),("the fact that","that"),
]

REDUNDANT = [
  ("free gift","gift"),("end result","result"),("final outcome","outcome"),("past history","history"),("added bonus","bonus"),
  ("unexpected surprise","surprise"),("advance planning","planning"),("close proximity","proximity"),
  ("completely finished","finished"),("revert back","revert"),("repeat again","repeat"),("return back","return"),
  ("join together","join"),("combine together","combine"),("collaborate together","collaborate"),("very unique","unique"),
  ("absolutely essential","essential"),("actual fact","fact"),("brief summary","summary"),("future plans","plans"),
  ("general consensus","consensus"),("new innovation","innovation"),("true fact","fact"),("basic fundamentals","fundamentals"),
  ("ATM machine","ATM"),("PIN number","PIN"),("LCD display","LCD"),("first began","began"),("still remains","remains"),
  ("final conclusion","conclusion"),("personal opinion","opinion"),("mutual cooperation","cooperation"),
  ("exact same","same"),("sum total","total"),("plan ahead","plan"),("postpone until later","postpone"),
  ("refer back","refer"),("reply back","reply"),("circle around","circle"),("merge together","merge"),
]

HEDGES = [
  ("I just wanted to","I wanted to"),("I just want to","I want to"),("just checking in","checking in"),
  ("just wanted to check","wanted to check"),("I was wondering if you could","could you"),("I was just wondering","I was wondering"),
  ("I'm no expert, but",""),("I'm not an expert, but",""),("I could be wrong, but",""),("I may be wrong, but",""),
  ("if that makes sense",""),
]

SPELLING = [
  ("alot","a lot"),("definately","definitely"),("definatly","definitely"),("seperate","separate"),("recieve","receive"),
  ("recieved","received"),("occured","occurred"),("occurence","occurrence"),("untill","until"),("wich","which"),
  ("becuase","because"),("beacuse","because"),("tommorow","tomorrow"),("tommorrow","tomorrow"),("accomodate","accommodate"),
  ("goverment","government"),("enviroment","environment"),("beleive","believe"),("wierd","weird"),("truely","truly"),
  ("thier","their"),("freind","friend"),("freinds","friends"),("begining","beginning"),("neccessary","necessary"),
  ("necessery","necessary"),("occassion","occasion"),("publically","publicly"),("embarass","embarrass"),
  ("existance","existence"),("independant","independent"),("noticable","noticeable"),("persue","pursue"),
  ("posession","possession"),("reccomend","recommend"),("recomend","recommend"),("relevent","relevant"),
  ("succesful","successful"),("sucessful","successful"),("tounge","tongue"),("arguement","argument"),("calender","calendar"),
  ("concious","conscious"),("curiousity","curiosity"),("febuary","February"),("foriegn","foreign"),("gaurd","guard"),
  ("happend","happened"),("immediatly","immediately"),("knowlege","knowledge"),("liason","liaison"),("millenium","millennium"),
  ("mispell","misspell"),("peice","piece"),("realy","really"),("remeber","remember"),("rythm","rhythm"),("sieze","seize"),
  ("sincerly","sincerely"),("speach","speech"),("sucess","success"),("suprise","surprise"),("threshhold","threshold"),
  ("tomatos","tomatoes"),("unforseen","unforeseen"),("vaccum","vacuum"),("wellcome","welcome"),
  ("acheive","achieve"),("adress","address"),("agressive","aggressive"),("apparantly","apparently"),("basicly","basically"),
  ("buisness","business"),("comming","coming"),("commited","committed"),("completly","completely"),("dissapoint","disappoint"),
  ("dissapointed","disappointed"),("excercise","exercise"),("experiance","experience"),("finaly","finally"),
  ("grammer","grammar"),("guarentee","guarantee"),("harrass","harass"),("interupt","interrupt"),("judgement","judgment"),
  ("lisence","license"),("maintainance","maintenance"),("mischievious","mischievous"),("neice","niece"),("payed","paid"),
  ("pharoah","pharaoh"),("possibile","possible"),("prefered","preferred"),("privelege","privilege"),("propoganda","propaganda"),
  ("questionaire","questionnaire"),("recieving","receiving"),("refered","referred"),("resturant","restaurant"),
  ("sargent","sergeant"),("similiar","similar"),("supercede","supersede"),("tendancy","tendency"),
  ("truley","truly"),("twelth","twelfth"),("tyrany","tyranny"),("underate","underrate"),("usally","usually"),
  ("writting","writing"),("yeild","yield"),("irregardless","regardless"),("supposably","supposedly"),("expresso","espresso"),
  ("probly","probably"),("prolly","probably"),("defenitely","definitely"),("diffrent","different"),("differnt","different"),
  ("beautifull","beautiful"),("buisy","busy"),("tonite","tonight"),("thru","through"),
]

APOSTROPHES = [
  ("dont","don't"),("doesnt","doesn't"),("didnt","didn't"),("isnt","isn't"),("wasnt","wasn't"),("arent","aren't"),
  ("werent","weren't"),("havent","haven't"),("hasnt","hasn't"),("hadnt","hadn't"),("couldnt","couldn't"),
  ("wouldnt","wouldn't"),("shouldnt","shouldn't"),("mustnt","mustn't"),("im","I'm"),("ive","I've"),("thats","that's"),
  ("whats","what's"),("theyre","they're"),("youre","you're"),("youve","you've"),("youll","you'll"),("theyve","they've"),
  ("weve","we've"),("itll","it'll"),("thatll","that'll"),("wouldve","would've"),("couldve","could've"),
  ("shouldve","should've"),("doesn't","doesn't"),
]

COMPARATIVES = """better worse more less rather other bigger smaller larger greater higher lower faster slower older
younger taller shorter longer harder easier cheaper stronger weaker richer poorer happier sadder wiser smarter nicer
colder hotter warmer cooler further farther heavier lighter darker brighter louder quieter safer busier
prettier funnier lazier crazier healthier sweeter""".split()

SUPERLATIVE_ADJ = """easiest biggest smallest largest greatest highest lowest fastest slowest oldest youngest tallest
shortest longest hardest cheapest strongest weakest richest poorest happiest saddest best worst nicest coldest hottest
warmest coolest heaviest lightest darkest brightest loudest quietest safest busiest smartest
prettiest funniest laziest craziest healthiest cleanest sweetest strangest""".split()

PLURAL_COUNT = """friends people cars books things items days hours minutes times problems mistakes errors options
choices calories words cups students children men women kids employees members users customers questions issues
bugs tasks emails messages photos pictures apples bottles chairs games""".split()

CLASSES = {
  "modal": "can could will would shall should may might must".split(),
  "subject": PRONOUNS["subject"],
  "object_pronoun": ["me","him","her","us","them"],
  "comparative": COMPARATIVES,
  "superlative": SUPERLATIVE_ADJ,
  "plural_count": PLURAL_COUNT,
  "neg_aux": "don't doesn't didn't can't cannot won't wouldn't couldn't shouldn't isn't aren't wasn't weren't haven't hasn't hadn't never".split(),
  "neg_do_modal": "don't doesn't didn't can't cannot won't wouldn't couldn't shouldn't mustn't".split(),
  "person": "i you he she we they".split(),
  "wh": "what where when why how who which".split(),
  "person_contraction": "i'm you're we're they're he's she's".split(),
  "its_possessed": "tail name owner own head eyes legs paws fur wings roof door screen battery size shape value price purpose place".split(),
  "possessed": "car house phone bag book idea turn job dog cat jacket keys coat seat fault money pen laptop umbrella room desk shoes".split(),
  "allowed_double": "that had bye no so ha haha now well very really yeah yes go".split(),
  "neg_object": ["nothing","nobody","nowhere","none","no"],
  # Not "say" or "said": "I didn't say no" is right (see double-negative-say).
  "neg_verb": """have has had do did see saw seen know knew want need get got hear heard find found tell told give gave
go goes went going come came doing like eat ate buy bought""".split(),
  "object_any": ["me","him","her","us","them","you"],
  "do_q": ["do","does","did"],
  "be": "am is are was were be been being".split(),
  "be_have_get": "am is are was were be been being get got getting gets".split(),
  "gerund_verb": "enjoy enjoys enjoyed enjoying avoid avoids avoided avoiding finish finishes finished finishing consider considers considered considering mind minds minded suggest suggests suggested suggesting recommend recommends recommended recommending imagine imagines imagined imagining deny denies denied denying".split(),
  "your_followers": "welcome going coming not so too really always never gonna kidding joking".split(),
  "its_followers": "a an the been not going getting so too really just all about over ok okay fine raining".split(),
  "place_preposition": "over in out from up down around back".split(),
  "their_verbs": "is are was were will has have would".split(),
}

# Agreement rules check the pronoun is the subject. "I", "he", "she", "we" and
# "they" are subjects wherever they stand, unless they end a joined subject
# ("You and I are", "He and she are"). "You" and "it" are objects too ("What I
# told you was true", "the people behind it are"), so those rules fire only
# where a clause starts: the sentence start, a conjunction, a verb such as
# "think" that takes a clause, or a comma.
JOINED = ["and", "or", "nor"]
CLAUSE_START = """and but or so because cause if when whenever while since although though that think thought
know knew guess hope bet said say says believe feel felt mean sure , ; :""".split()
WH = CLASSES["wh"] + ["whose", "whom"]

# A contraction typed without its apostrophe ("dont") is a missing-apostrophe
# fix of its own, but the rules about the word must still see it: "he dont
# know" needs "doesn't", not "don't". Only bare forms that are not words.
BARE = {b.lower(): a for a, b in APOSTROPHES if a != b.lower()}
# "cant" and "wont" are words too (cant is hypocritical talk, wont is habit), so
# they are not in APOSTROPHES and are fixed only beside a subject or a verb
# (CANT_WONT below). The rules about the word still see them: "he cant goes".
BARE.update({"can't": "cant", "won't": "wont"})
for _name in ("neg_aux", "neg_do_modal"):
    CLASSES[_name] = CLASSES[_name] + [BARE[w] for w in CLASSES[_name] if w in BARE]


def bare(match):
    """`match` with every contraction in it also matching its bare form."""
    out = []
    for part in match.split(" "):
        if part.startswith("{") or part in ("^", "$"):
            out.append(part)
            continue
        alts = part.split("|")
        alts += [BARE[a] for a in alts if a in BARE and BARE[a] not in alts]
        out.append("|".join(alts))
    return " ".join(out)


def r(match, replace, kind, message=None, rid=None, bare_forms=True):
    d = {"match": bare(match) if bare_forms else match, "replace": replace, "kind": kind}
    if message: d["message"] = message
    if rid: d["id"] = rid
    return d

RULES = []
# Correctness: confusables in context the tagger leaves alone.
RULES += [
  r("{comparative} then", "$1 than", "confused_words", rid="then-than"),
  r("rather {verb_base} then", "$1 $2 than", "confused_words", rid="rather-then"),
  r("it's {its_possessed}", "its $2", "confused_words", rid="its-possessed"),
  r("could|should|would|must|might of", "$1 have", "confused_words", rid="could-of"),
  r("could|should|would|must|might of {verb_inflected}", "$1 have $3", "confused_words", rid="could-of-done"),
  r("^ your welcome", "you're $2", "confused_words", rid="your-welcome"),
  r("your {your_followers}", "you're $2", "confused_words", rid="your-youre"),
  r("its {its_followers}", "it's $2", "confused_words", rid="its-it-s"),
  r("it's own", "its own", "confused_words", rid="its-own"),
  r("^ their {their_verbs}", "there $2", "confused_words", rid="their-is"),
  r("their going|coming|doing|not|gonna", "they're $2", "confused_words", rid="their-going"),
  r("{place_preposition} their $", "$1 there", "confused_words", rid="over-their"),
  r("{place_preposition} they're $", "$1 there", "confused_words", rid="over-theyre"),
  r("who's {possessed}", "whose $2", "confused_words", rid="whos-car"),
  r("^ whose coming|going|there|here|that|this|in|next", "who's $2", "confused_words", rid="whose-coming"),
  r("^ were going|coming|leaving|here|done|ready|late|almost|not", "we're $2", "confused_words", rid="were-going"),
  # Not in a question: in "How can understanding help?" the word after the modal is its subject.
  dict(r("{modal} {verb_inflected}", "$1 ${base:2}", "verb_form", "verb_form.after", rid="modal-base"), notAtStart=True, notAfter=WH),
  dict(r("{modal} not {verb_inflected}", "$1 $2 ${base:3}", "verb_form", "verb_form.modal_not", rid="modal-not-base"), notAtStart=True, notAfter=WH),
  r("{neg_do_modal} {verb_inflected}", "$1 ${base:2}", "verb_form", "verb_form.after", rid="neg-base"),
  r("do|does|did not {verb_inflected}", "$1 $2 ${base:3}", "verb_form", "verb_form.modal_not", rid="do-not-base"),
  # At the start, or after a question word: "Who did you gave the keys to?"
  dict(r("{do_q} {subject} {verb_inflected}", "$1 $2 ${base:3}", "verb_form", "verb_form.do", rid="do-question-base"), after=WH),
  r("have|has|had {simple_past}", "$1 ${participle:2}", "verb_form", "verb_form.after", rid="have-participle"),
  r("{neg_aux} {neg_verb} {neg_object}", "$1 $2 ${any:3}", "double_negative", rid="double-negative"),
  # "Say no" is a phrase of its own: "I didn't say no to him".
  r("{neg_aux} say|said nothing|nobody|nowhere|none", "$1 $2 ${any:3}", "double_negative", rid="double-negative-say"),
  r("{neg_aux} {neg_verb} {object_any} nothing|nobody|nowhere|none", "$1 $2 $3 ${any:4}", "double_negative", rid="double-negative-object"),
  r("there isn't|aren't|wasn't|weren't no|nothing|nobody", "$1 $2 ${any:3}", "double_negative", rid="double-negative-there"),
  # Subject-verb agreement the rules can be sure of without the model.
  r("{wh} is you|we|they", "$1 are $3", "agreement", "Use “are” with “{3}”.", rid="wh-is-you"),
  r("{wh} was you|we|they", "$1 were $3", "agreement", "Use “were” with “{3}”.", rid="wh-was-you"),
  dict(r("we|they is", "$1 are", "agreement", "Use “are” with “{1}”.", rid="they-is"), notAfter=JOINED),
  dict(r("you is", "$1 are", "agreement", "Use “are” with “{1}”.", rid="you-is"), after=CLAUSE_START),
  dict(r("we|they was", "$1 were", "agreement", "Use “were” with “{1}”.", rid="they-was"), notAfter=JOINED),
  dict(r("you was", "$1 were", "agreement", "Use “were” with “{1}”.", rid="you-was"), after=CLAUSE_START),
  dict(r("i is|are", "$1 am", "agreement", "Use “am” with “I”.", rid="i-is"), notAfter=JOINED),
  dict(r("he|she are", "$1 is", "agreement", "Use “is” with “{1}”.", rid="he-are"), notAfter=JOINED),
  dict(r("it are", "$1 is", "agreement", "Use “is” with “{1}”.", rid="it-are"), after=CLAUSE_START),
  dict(r("he|she don't", "$1 doesn't", "agreement", "Use “doesn't” with “{1}”.", rid="he-dont"), notAfter=JOINED),
  dict(r("it don't", "$1 doesn't", "agreement", "Use “doesn't” with “{1}”.", rid="it-dont"), after=CLAUSE_START),
  dict(r("i|we|they doesn't", "$1 don't", "agreement", "Use “don't” with “{1}”.", rid="they-doesnt"), notAfter=JOINED),
  dict(r("you doesn't", "$1 don't", "agreement", "Use “don't” with “{1}”.", rid="you-doesnt"), after=CLAUSE_START),
  r("most {superlative}", "$2", "comparison", rid="most-superlative"),
  r("more better|worse", "$2", "comparison", rid="more-comparative"),
  # Not "more older people", which is more people who are older.
  r("more|most {comparative_er} than", "$2 $3", "comparison", rid="more-comparative-than"),
  dict(r("more {comparative_er} $", "$2", "comparison", rid="more-comparative-end"),
       after="is are was were be been being looks look seems seem getting get got feel feels much even way far lot".split()),
  r("less {plural_count}", "fewer $2", "word_choice", "“Fewer” is for things you can count, like “{2}”.", rid="less-fewer"),
  r("{gerund_verb} to {verb_base}", "$1 ${ing:3}", "verb_form", "After “{1}”, use the -ing form: “{replacement}”.", rid="gerund-after"),
  r("look|looking|looked forward to {verb_base}", "$1 $2 $3 ${ing:4}", "verb_form", "After “look forward to”, use the -ing form: “{replacement}”.", rid="look-forward"),
  r("thanks for {verb_base} {object_pronoun}", "$1 $2 ${ing:3} $4", "verb_form", "After “for”, use the -ing form: “{replacement}”.", rid="thanks-for-ing"),
  r("thank you for {verb_base} {object_pronoun}", "$1 $2 $3 ${ing:4} $5", "verb_form", "After “for”, use the -ing form: “{replacement}”.", rid="thank-you-for-ing"),
  r("{person_contraction} used to {verb_base}", "$1 $2 $3 ${ing:4}", "verb_form", "“Used to” meaning “accustomed to” takes the -ing form: “{replacement}”.", rid="used-to-ing"),
  r("{person} am|are|is|was|were|get|got used to {verb_base}", "$1 $2 $3 $4 ${ing:5}", "verb_form", "“Used to” meaning “accustomed to” takes the -ing form: “{replacement}”.", rid="be-used-to-ing"),
  r("between you and I", "$1 $2 $3 me", "pronoun", "pronoun.object", rid="between-you-and-me"),
  r("^ me and {object_pronoun}", "${subject:3} and I", "pronoun", "Use the subject forms when they start the sentence: “{replacement}”.", rid="me-and-him"),
  r("^ {object_pronoun} and me", "${subject:1} and I", "pronoun", "Use the subject forms when they start the sentence: “{replacement}”.", rid="him-and-me"),
  r("^ me and {name}", "$3 and I", "pronoun", "Use “I” when it is part of the subject, and put yourself last: “{replacement}”.", rid="me-and-name"),
  r("for all intensive purposes", "for all intents and purposes", "word_choice", rid="intensive-purposes"),
  r("one in the same", "one and the same", "word_choice", rid="one-in-the-same"),
  r("case and point", "case in point", "word_choice", rid="case-and-point"),
  r("nip it in the butt", "nip it in the bud", "word_choice", rid="nip-in-the-bud"),
  r("could care less", "couldn't care less", "word_choice", rid="could-care-less"),
  r("{word} {same}", "$1", "repeated_word", rid="repeated-word"),
]

# ── Packs from the 2026-11 gap analysis (grammar-gap-analysis.md, A4–A7) ──
# Everyday mistakes Grammarly catches and the model does not: closed lists,
# so each fires only on words it names.

# Irregular plurals given a regular ending: forms that are no word at all.
IRREGULAR_PLURALS = [
  ("childs","children","child"),("womans","women","woman"),
  ("tooths","teeth","tooth"),("sheeps","sheep","sheep"),
  ("deers","deer","deer"),("fishs","fish","fish"),("wifes","wives","wife"),
  ("lifes","lives","life"),("halfs","halves","half"),("shelfs","shelves","shelf"),
  ("thiefs","thieves","thief"),("persones","people","person"),("childrens","children","child"),
]
# The same mistake where the form is also a verb ("he mans the desk", "she
# foots the bill", "he wolfs it down"): only after a number or a word that
# starts a noun phrase, or before a plural verb ("kitchen knifes are").
AMBIGUOUS_PLURALS = [
  ("mans","men","man"),("foots","feet","foot"),("mouses","mice","mouse"),("gooses","geese","goose"),
  ("knifes","knives","knife"),("wolfs","wolves","wolf"),
]
PLURAL_LEAD = """two three four five six seven eight nine ten twelve twenty several many few both these those
my your his her our their the""".split()
# Nouns with no plural. Not "breads" (kinds of bread) or "evidences" (a verb).
UNCOUNTABLE = [
  ("informations","information"),("furnitures","furniture"),("homeworks","homework"),("advices","advice"),
  ("equipments","equipment"),("luggages","luggage"),("baggages","baggage"),("knowledges","knowledge"),
  ("feedbacks","feedback"),("softwares","software"),("hardwares","hardware"),("sceneries","scenery"),
  ("jewelries","jewelry"),("jewelleries","jewellery"),("machineries","machinery"),
  ("researchs","research"),("trafics","traffic"),("musics","music"),
]

# Irregular verbs given a regular "-ed": "eated", "buyed". Generated from
# IRREGULAR, less the forms that are words in their own right (SCOWL size 60:
# "lied", "hanged", "lighted", "shined", "seed", "bed", ...).
REAL_REGULARIZED = set("""bed seed leaved payed sited lied leaded wined singed flied hided ringed putted costed
hanged lighted teared waked shined""".split())


def _groups(b):
    g, inside = 0, False
    for c in b:
        v = c in "aeiou"
        if v and not inside:
            g += 1
        inside = v
    return g


def _doubles(b):
    if len(b) < 3:
        return False
    a, m, c = b[-3], b[-2], b[-1]
    if c in "wxy" or c in "aeiou" or m not in "aeiou" or a in "aeiou":
        return False
    return _groups(b) == 1


def _regular_past(b):
    if b.endswith("e"):
        return b + "d"
    if b.endswith("y") and len(b) > 1 and b[-2] not in "aeiou":
        return b[:-1] + "ied"
    if _doubles(b):
        return b + b[-1] + "ed"
    return b + "ed"


REGULARIZED = []
for _row in IRREGULAR:
    _base, _past, _participle = _row[0], _row[1], _row[2]
    _forms = [_regular_past(_base)] + ([_base + "ed"] if _doubles(_base) else [])
    for _f in _forms:
        if _f not in (_past, _participle) and _f not in REAL_REGULARIZED and (_f, _base) not in [(x, y) for x, y, _, _ in REGULARIZED]:
            REGULARIZED.append((_f, _base, _past, _participle))

# Words that take a capital wherever they stand. Not "may", "march", "august",
# "turkey", "china", "polish" or "jordan", which are words in lower case too.
PROPER = """monday tuesday wednesday thursday friday saturday sunday january february april june july
september october november december christmas easter halloween thanksgiving hanukkah ramadan diwali
english french german spanish italian portuguese russian chinese japanese korean hindi arabic dutch greek
turkish swedish norwegian danish finnish polish? hebrew urdu bengali punjabi tamil vietnamese thai indonesian
american british canadian australian indian mexican african european asian brazilian irish scottish
america canada mexico france germany spain italy japan india england britain australia brazil russia
egypt ireland scotland europe asia africa london paris tokyo berlin sydney toronto chicago boston seattle
texas california florida""".split()
PROPER = [w for w in PROPER if not w.endswith("?")]

# Feelings: "-ing" is what causes it, "-ed" is how you feel. "I'm interesting
# in the job" means "interested". Only "I" or "we", and only before the
# preposition the feeling takes: "I'm boring" and "She is interesting in
# person" can mean just that, and "relaxing in", "worrying about", "tiring
# of" and "annoying with" are verbs doing what they say. Nor "amazing at",
# "surprising at", "shocking at" or "exciting for" ("I'm amazing at chess").
# "by nature", "by far": a phrase of its own, not what caused the feeling.
BY_IDIOMS = "nature far now then design default comparison contrast birth trade choice".split()
EMOTIONS = {
  "bore": "of with in", "interest": "in", "excite": "about", "confuse": "about by", "embarrass": "about by",
  "frighten": "of by", "surprise": "by", "disappoint": "in with by", "amaze": "by", "amuse": "by",
  "depress": "about by", "exhaust": "by from", "frustrate": "with by about", "satisfy": "with by",
  "shock": "by", "terrify": "of by", "scare": "of by", "thrill": "about by with", "overwhelm": "by with",
}


def _ing(base):
    if base.endswith("e") and not base.endswith("ee"):
        return base[:-1] + "ing"
    return base + "ing"


def _ed(base):
    if base.endswith("e"):
        return base + "d"
    if base.endswith("y") and base[-2] not in "aeiou":
        return base[:-1] + "ied"
    return base + "ed"


# Words that open a sentence and take a comma after them. Not "still",
# "first", "also" or "clearly", which open plain sentences too ("Still
# waiting", "Clearly state your name").
# Not "besides", which is as often a preposition ("Besides being expensive,
# it is slow"). The comma goes in only when a clause starts right after
# ({clause_start}): "However I think", not "However hard you try",
# "Similarly sized boxes" or "Surprisingly good food".
INTRODUCTORY = """however unfortunately fortunately luckily sadly thankfully hopefully additionally furthermore
moreover meanwhile therefore nevertheless nonetheless consequently similarly likewise ultimately frankly honestly
actually anyway anyways interestingly surprisingly apparently personally""".split()
CLAUSE_START_WORDS = """i you he she we they it there this that these those my your his her our their its the a an
i'm im i've i'll i'd you're you've you'll we're we've we'll they're they've they'll he's she's it's there's that's
let's nobody everyone everybody someone somebody nothing everything no some most""".split()
# What opens a sentence before its main clause: a comma after the opening is
# no list ("After lunch, Sam and Alex left").
OPENERS = sorted(set("""after before during in on at by for from since until till with without within through over
under around about across behind beyond near if when whenever while although though because once unless as
yesterday today tomorrow tonight later then now finally first next lastly meanwhile recently suddenly however
hi hey hello thanks yes no well so ok okay dear oh sorry please besides""".split() + INTRODUCTORY))

# A finite "be" later in the sentence makes "What you need" a noun clause, not a question.
FINITE_BE = "is was are were isn't wasn't".split()

# Where an "if" clause can start besides the sentence's start.
IF_OPENS = [",", "and", "but", "so", "then", "or"]

# Durations "since" cannot count: "since three years" is "for three years".
DURATIONS = "seconds minutes hours days weeks months years decades ages".split()
DURATION_ONE = "second minute hour day week month year decade while".split()
COUNTS = "two three four five six seven eight nine ten eleven twelve fifteen twenty thirty several many few".split()

SUBJECTS_AT = "math maths science english french spanish chess sports football soccer tennis basketball cooking singing dancing drawing painting writing languages physics chemistry biology history art music coding programming".split()

CLASSES.update({
  "comparative_er": [w for w in COMPARATIVES if w not in ("more", "less", "rather", "other", "further", "farther")],
  "introductory": [w for w in INTRODUCTORY if w != "however"],
  "clause_start": CLAUSE_START_WORDS,
  "interesting_in": "person many some a an real every all her his their its own that so such how".split(),
  "plural_lead": PLURAL_LEAD,
  "duration": DURATIONS,
  "duration_one": DURATION_ONE,
  "count": COUNTS,
  "day": "monday tuesday wednesday thursday friday saturday sunday".split(),
  "subject_at": SUBJECTS_AT,
  "be_person": "i'm im you're we're they're he's she's".split(),
  "be_plural_person": "i'm im you're we're they're".split(),
  # Words before "if"/"when" that make it a question being reported, where
  # "will" is right: "I wonder if he will come", "ask him if he will".
  "indirect": """know knows knew wonder wonders wondered ask asks asked sure idea tell told see decide decided
wondering unclear clear whether me him her us them you unsure uncertain certain doubt doubtful curious check
checking confirm remember forget asking clue matter depends find learn""".split(),
  "have_aux": "have has had haven't hasn't hadn't havent hasnt hadnt".split(),
  "past_marker": "yesterday".split(),
  # Base forms that are also another verb's past: "Yesterday I lay on the couch" is "lie".
  "past_too": sorted(w for w in set(VERBS) | {t[0] for t in IRREGULAR}
                     if any(w in (t[1], t[2]) and w != t[0] for t in IRREGULAR)),
  "past_unit": "night week month year weekend summer winter spring time".split(),
})

RULES += [r(a, b, "noun_number", f"The plural of “{sing}” is “{b}”.", rid="plural-" + a) for a, b, sing in IRREGULAR_PLURALS]
RULES += [r(a, b, "noun_number", "noun_number.uncountable", rid="uncountable-" + a) for a, b in UNCOUNTABLE]
for a, b, sing in AMBIGUOUS_PLURALS:
    RULES.append(r("{plural_lead} " + a, "$1 " + b, "noun_number", f"The plural of “{sing}” is “{b}”.", rid="plural-" + a))
    RULES.append(r("{number} " + a, "$1 " + b, "noun_number", f"The plural of “{sing}” is “{b}”.", rid="plural-number-" + a))
    RULES.append(r(a + " are|were|aren't|weren't", b + " $2", "noun_number", f"The plural of “{sing}” is “{b}”.", rid="plural-verb-" + a))
# Pasts heard in speech but not written: "he brung it". Not "thunk", a
# word of its own in code ("the thunk returns a value").
REGULARIZED += [("brung", "bring", "brought", "brought"), ("brang", "bring", "brought", "brought")]
for f, base, past, participle in REGULARIZED:
    # After "have", the participle; anywhere else, the past.
    if participle != past:
        RULES.append(r(f"have|has|had|having|been {f}", f"$1 {participle}", "verb_form",
                       f"“{base}” is irregular: after “{{1}}”, use “{participle}”.", rid=f"irregular-have-{f}"))
    RULES.append(r(f, past, "verb_form", f"“{base}” is irregular: its past is “{past}”.", rid=f"irregular-{f}"))
RULES += [
  # A participle used as the past, with no "have": "I seen him", "they done it".
  dict(r("i|you|we|they|he|she seen", "$1 saw", "verb_form", "Use “saw”, or “have seen”.", rid="seen-as-past"), notAfter=JOINED + CLASSES["have_aux"]),
  dict(r("i|you|we|they|he|she done it|that|this|everything|nothing", "$1 did $3", "verb_form", "Use “did”, or “have done”.", rid="done-as-past"), notAfter=JOINED + CLASSES["have_aux"]),
] + [
  dict(r(f"{p} been", f"{c} been", "missing_word", f"It looks like “have” is missing: “{c} been”.", rid=f"{p}-been"), notAfter=JOINED + CLASSES["have_aux"])
  for p, c in [("i", "I've"), ("we", "we've"), ("they", "they've"), ("you", "you've")]
] + [
  # Feelings.
  # Redundancy with the object in between: "return it back".
  r("return|returned|returning|returns {object_pronoun} back", "$1 $2", "redundancy", "redundancy.remove", rid="return-it-back"),
  r("repeat|repeated|repeating|repeats {object_pronoun} again", "$1 $2", "redundancy", "redundancy.remove", rid="repeat-it-again"),
  # Prepositions and collocations learners of English mix up.
  r("discuss|discussed|discussing|discusses about", "$1", "preposition", "You “discuss” something; “about” isn't needed.", rid="discuss-about"),
  r("mention|mentioned|mentioning|mentions about", "$1", "preposition", "You “mention” something; “about” isn't needed.", rid="mention-about"),
  r("emphasize|emphasized|emphasise|emphasised on", "$1", "preposition", "You “emphasize” something; “on” isn't needed.", rid="emphasize-on"),
  r("married with me|him|them|you|us", "$1 to $3", "preposition", "You are married “to” someone.", rid="married-with"),
  r("arrive|arrived|arriving|arrives to the|my|his|their|our|your|this|work|school", "$1 at $3", "preposition", "You arrive “at” a place.", rid="arrive-to"),
  # Only before a clause or a pronoun: "explained me the problem" reads best as
  # "explained the problem to me", which a rule cannot reorder.
  r("explain|explained|explaining|explains me|him|her|us|them how|what|why|where|when|who|that|everything|it|this",
    "$1 to $2 $3", "preposition", "You explain something “to” someone.", rid="explain-me"),
  # Not "her", which also owns: "He said her name".
  r("said me|him|us|them", "told $2", "word_choice", "You “tell” someone something; you “say” something “to” someone.", rid="said-me"),
  # Not before "ago": "since three years ago" names a point in time.
  dict(r("since {count} {duration}", "for $2 $3", "preposition", "“For” goes with a length of time; “since” with a point in time.", rid="since-duration"), notBefore=["ago"]),
  dict(r("since {number} {duration}", "for $2 $3", "preposition", "“For” goes with a length of time; “since” with a point in time.", rid="since-number-duration"), notBefore=["ago"]),
  dict(r("since a|an {duration_one}", "for $2 $3", "preposition", "“For” goes with a length of time; “since” with a point in time.", rid="since-a-duration"), notBefore=["ago"]),
  r("on|in {clock_time}", "at $2", "preposition", "Use “at” with a time of day.", rid="at-clock"),
  r("on|in {number} am|pm|o'clock", "at $2 $3", "preposition", "Use “at” with a time of day.", rid="at-clock-words"),
  r("in {day}", "on ${capital:2}", "preposition", "Use “on” with a day.", rid="on-day"),
  r("i|we|they|you am|are agree|disagree", "$1 $3", "extra_word", "“Agree” is a verb, so it needs no “am” or “are”.", rid="am-agree"),
  r("he|she|it is agree|disagree", "$1 ${third:3}", "extra_word", "“Agree” is a verb, so it needs no “is”.", rid="is-agree"),
  r("i|we|they|you|he|she|it was|were agree|disagree", "$1 ${past:3}", "extra_word",
    "“Agree” is a verb, so it needs no “{2}”: “{replacement}”.", rid="was-agree"),
  r("{be_plural_person} agree|disagree", "${subject:1} $2", "extra_word", "“Agree” is a verb, so it needs no “am” or “are”.", rid="contraction-agree"),
  r("good|bad|better|best|great|terrible|excellent in {subject_at}", "$1 at $3", "preposition", "You are good “at” something.", rid="good-at"),
  r("depend|depends|depended|depending of", "$1 on", "preposition", "You depend “on” something.", rid="depend-on"),
  r("interested on|for", "$1 in", "preposition", "You are interested “in” something.", rid="interested-in"),
  r("afraid from", "$1 of", "preposition", "You are afraid “of” something.", rid="afraid-of"),
  r("proud on", "$1 of", "preposition", "You are proud “of” someone.", rid="proud-of"),
  r("listen|listened|listening|listens music|me|him|her|us|them", "$1 to $2", "preposition", "You listen “to” something.", rid="listen-to"),
  r("reply|replied|replying|replies me|him|her|us|them", "$1 to $2", "preposition", "You reply “to” someone.", rid="reply-to"),
  r("cope|coped|coping|copes up with", "$1 $3", "extra_word", "“Cope with” needs no “up”.", rid="cope-up"),
  r("recommend|recommended|recommends|suggest|suggested|suggests me|him|her|us|them to {verb_base}", "$1 that ${subject:2} $4",
    "verb_form", "After “{1}”, use “that” and a clause: “{replacement}”.", rid="recommend-me-to"),
  # Questions without their helper verb.
  # Not "What you need is rest", where the question word starts a noun clause.
  dict(r("^ what|where|when|why|how|who you|we|they {verb_ing}", "$1 are $2 $3", "missing_word", "missing_word.verb", rid="wh-are-ing"), unlessLater=FINITE_BE),
  dict(r("^ what|where|when|why|how|who he|she|it {verb_ing}", "$1 is $2 $3", "missing_word", "missing_word.verb", rid="wh-is-ing"), unlessLater=FINITE_BE),
  # Only a question: "What you think matters" and "What you need depends on
  # it" are statements whose verb is no form of "be".
  dict(r("^ what|where|when|why|how you|we|they want|need|think|mean|like|have|know|do|say", "$1 do $2 $3", "missing_word", "missing_word.verb", rid="wh-do"),
       unlessLater=FINITE_BE, question=True),
  dict(r("^ why you|we|they didn't|didnt|don't|dont|can't|cant|won't|wont {verb_base}", "$1 $3 $2 $4", "word_choice",
    "In a question, the helper verb comes before the subject: “{replacement}”.", rid="why-you-didnt"), question=True),
  # Only questions: "How much that costs varies", "Why you didn't call
  # matters" are statements.
  dict(r("^ how much|many it|this|that {verb_inflected}", "$1 $2 does $3 ${base:4}", "missing_word", "missing_word.verb", rid="how-much-does"),
       unlessLater=FINITE_BE, question=True),
  # A question's helper verb agrees with the pronoun after it: "Do she like
  # it?", "Why is they late?". The tagger's agreement looks for the subject
  # before the verb, so it never sees these. Only pronouns, whose number is
  # certain, only questions, and not a joined subject ("Are he and his wife
  # coming?"). No "were he": "Were he to leave, would she follow?" is right.
  *[dict(r(f"^ {wh}{aux} {subj}", f"{lead}{fix} ${n}", "agreement", rid=f"q-{rid}{'-wh' if wh else ''}"),
         question=True, notBefore=JOINED)
    for wh, lead, n in (("", "", 2), ("what|where|when|why|how|who ", "$1 ", 3))
    for aux, subj, fix, rid in (
      ("do", "he|she|it", "does", "does"),
      ("does", "i|you|we|they", "do", "do"),
      ("don't", "he|she|it", "doesn't", "doesnt"),
      ("doesn't", "i|you|we|they", "don't", "dont"),
      ("is", "you|we|they", "are", "are"),
      ("are", "he|she|it", "is", "is"),
      ("isn't", "you|we|they", "aren't", "arent"),
      ("aren't", "he|she|it", "isn't", "isnt"),
      ("was", "you|we|they", "were", "were"),
      ("has", "i|you|we|they", "have", "have"),
      ("have", "he|she|it", "has", "has"),
    )],
  # A time in the past, said in the present: "Yesterday I go".
  r("^ yesterday {subject} {verb_base&!past_too}", "$1 $2 ${past:3}", "verb_form", "“{1}” is in the past, so use “{replacement}”.", rid="yesterday-past"),
  r("^ yesterday {subject} {verb_inflected}", "$1 $2 ${past:3}", "verb_form", "“{1}” is in the past, so use “{replacement}”.", rid="yesterday-past-inflected"),
  r("^ yesterday , {subject} {verb_base&!past_too}", "$1 $2 $3 ${past:4}", "verb_form", "“{1}” is in the past, so use “{replacement}”.", rid="yesterday-comma-past"),
  r("^ last {past_unit} {subject} {verb_base&!past_too}", "$1 $2 $3 ${past:4}", "verb_form", "“{1} {2}” is in the past, so use “{replacement}”.", rid="last-week-past"),
  r("^ last {past_unit} , {subject} {verb_base&!past_too}", "$1 $2 $3 $4 ${past:5}", "verb_form", "“{1} {2}” is in the past, so use “{replacement}”.", rid="last-week-comma-past"),
  # "if"/"when" take the present for the future: "if I will see him" is "if I
  # see him". After "if" and "unless" only with "I" or "we": "If you will
  # help me" and "if he will apologise" ask for willingness, where "will" is
  # right. After "when", "once", "until", "before" and "after", any subject.
  # "if" also asks a question ("I'm unsure if I will be there"), so an
  # "if" clause only where one starts: the sentence, or after a comma or
  # "and"/"but"/"so". The time words take any place but a reported question.
  dict(r("if|unless i will be", "$1 I am", "verb_form",
         "After “{1}”, use the present for the future: “{result}”.", rid="if-i-will-be"), after=IF_OPENS),
  dict(r("if|unless we will be", "$1 $2 are", "verb_form",
         "After “{1}”, use the present for the future: “{result}”.", rid="if-we-will-be"), after=IF_OPENS),
  dict(r("when|once|until|before|after i will be", "$1 I am", "verb_form",
         "After “{1}”, use the present for the future: “{result}”.", rid="when-i-will-be"), notAfter=CLASSES["indirect"]),
  dict(r("when|once|until|before|after we will be", "$1 $2 are", "verb_form",
         "After “{1}”, use the present for the future: “{result}”.", rid="when-we-will-be"), notAfter=CLASSES["indirect"]),
  dict(r("when|once|until|before|after you|they will be", "$1 $2 are", "verb_form",
         "After “{1}”, use the present for the future: “{result}”.", rid="when-will-be"), notAfter=CLASSES["indirect"]),
  dict(r("when|once|until|before|after he|she|it will be", "$1 $2 is", "verb_form",
         "After “{1}”, use the present for the future: “{result}”.", rid="when-will-be-third"), notAfter=CLASSES["indirect"]),
  dict(r("if|unless i|we will {verb_base}", "$1 $2 $4", "verb_form",
         "After “{1}”, use the present for the future: “{result}”.", rid="if-will"), after=IF_OPENS),
  dict(r("when|once|until|before|after i|we will {verb_base}", "$1 $2 $4", "verb_form",
         "After “{1}”, use the present for the future: “{result}”.", rid="when-i-will"), notAfter=CLASSES["indirect"]),
  dict(r("when|once|until|before|after you|they will {verb_base}", "$1 $2 $4", "verb_form",
         "After “{1}”, use the present for the future: “{result}”.", rid="when-will"), notAfter=CLASSES["indirect"]),
  dict(r("when|once|until|before|after he|she|it will {verb_base}", "$1 $2 ${third:4}", "verb_form",
         "After “{1}”, use the present for the future: “{result}”.", rid="when-will-third"), notAfter=CLASSES["indirect"]),
  r("if i|he|she|it was you|him|her|them", "$1 $2 were $4", "verb_form", "In “if I were you”, use “were”.", rid="if-i-were"),
  # Commas after an opening word.
  r("^ {introductory} {clause_start}", "$1 , $2", "comma", "comma.introductory", rid="comma-introductory"),
  # "However you look at it, …" means "no matter how": its clause ends in a
  # comma before the main one. Only "However I think …" with no comma after.
  dict(r("^ however {clause_start}", "$1 , $2", "comma", "comma.introductory", rid="comma-however"), unlessLater=[","]),
  # "a" or "an", by the sound the next word starts with.
  r("a {vowel_sound}", "an $2", "article", "article.a_to_an", rid="a-an"),
  r("an {consonant_sound}", "a $2", "article", "article.an_to_a", rid="an-a"),
  # Capitals.
  # Not "jersey": "I bought a new jersey".
  r("new york|zealand|delhi", "New ${capital:2}", "capitalization", "capitalization.proper", rid="cap-new-x"),
  # The serial (Oxford) comma, a style choice: off unless the user turns it
  # on. Only a one-word last-but-one item, not after a greeting ("Hi, Sam
  # and Alex"), not after an opening phrase ("After lunch, Sam and Alex
  # left"), where the comma before is no list's, and not between commas
  # ("My friends, Sam and Alex, are here"), which name what came before.
  dict(r(", {word} and|or {word}", "$1 $2 , $3 $4", "comma", "Add a comma before “{3}” to end a list (the serial comma).",
         rid="serial-comma"), optIn="serial_comma",
       notAfter="hi hey hello thanks yes no well so ok okay dear oh sorry please".split(), notAfterOpening=OPENERS,
       notBefore=[","]),
]
# "when" also reports a question ("I'm unsure when we will arrive", "The
# question is when we will"), so, like "if", it loses "will" only where its
# clause starts; "once", "until", "before" and "after" keep their rules.
for _rule in list(RULES):
    if _rule["match"].startswith("when|once|until|before|after "):
        _rule["match"] = _rule["match"].replace("when|once|until|before|after ", "once|until|before|after ", 1)
        _twin = dict(_rule, match="when " + _rule["match"][len("once|until|before|after "):], id=_rule["id"] + "-when", after=IF_OPENS)
        _twin.pop("notAfter", None)
        RULES.insert(RULES.index(_rule) + 1, _twin)
_FEELING = "“{original}” describes what causes the feeling; “{replacement}” is how you feel."
for b, prepositions in EMOTIONS.items():
    ing, ed, after = _ing(b), _ed(b), prepositions.replace(" ", "|")
    RULES.append(dict(r(f"i'm|im|we're {ing} {after}", f"$1 {ed} $3", "word_choice", _FEELING, rid=f"feeling-{ing}"), notBefore=BY_IDIOMS))
    RULES.append(dict(r(f"i|we am|are|was|were {ing} {after}", f"$1 $2 {ed} $4", "word_choice", _FEELING, rid=f"feeling-be-{ing}"), notBefore=BY_IDIOMS))
    RULES.append(dict(r(f"i|we am|are|was|were so|very|really|too|getting {ing} {after}", f"$1 $2 $3 {ed} $5", "word_choice", _FEELING, rid=f"feeling-so-{ing}"), notBefore=BY_IDIOMS))
# "He is interesting in music" means "interested": any subject, but not
# before what describes the person ("interesting in person", "in many ways").
# Only after a person: "The book is interesting in places" is right.
RULES.append(r("he|she|they|you is|are|was|were interesting in {!interesting_in}", "$1 $2 interested $4 $5",
               "word_choice", _FEELING, rid="feeling-interesting-any"))
RULES.append(r("he's|she's|they're|you're interesting in {!interesting_in}", "$1 interested $3 $4",
               "word_choice", _FEELING, rid="feeling-interesting-any-contraction"))
# ── Packs from the 2026-12 category audit ────────────────────────────────
# tools/grammar-eval/categories_en.jsonl scores the check per kind of mistake
# (docs/writing-check-coverage.md). These close the weakest kinds: word
# order, pronoun case, countable nouns, apostrophes, missing "be", and the
# confusables the model leaves alone. Closed lists and fixed neighbours, as
# everywhere above: a rule fires only on words it names. They go first, ahead
# of the older rules, so "When you will arrive?" is reordered rather than
# losing its "will", and "Me and her sister" is not read as "me and her".
END_MARKS = [".", "!", "?", ","]
WORD_ORDER = "Put the words in this order: “{replacement}”."
MISSING_BE = "It looks like a verb is missing: “{replacement}”."
PROFESSIONS = """teacher doctor nurse student engineer lawyer artist architect actor actress accountant designer
developer programmer manager writer singer dancer chef cook driver farmer pilot dentist scientist journalist
photographer waiter waitress musician painter plumber electrician mechanic officer soldier editor economist analyst
assistant consultant""".split()
# Nouns with no plural, after "many" or "a few" ("too many sugar"). Not "time"
# ("many time zones" is right, "many time" means "many times"), nor "work".
MASS = "money water milk sugar traffic noise information advice homework furniture luggage fun coffee food rice bread salt".split()
MASS_NEXT = "do does did is was left in on for at to today tonight now this that you we they i he she".split()
# What a pronoun and the verbs that take a person as their object come before
# in "to John and I" / "invited my sister and I". Not "said", "thought" or
# "like", which a subject can follow ("I said John and I would go").
OBJECT_LEAD = """to for with from at about of behind near by invited invite told tell asked ask called call gave give
praised praise thanked thank helped help met meet joined join sent send visited visit took take brought bring showed
show taught teach paid pay""".split()
# What may follow "… and I" when it is an object: the end, or a word that
# cannot start a clause. Not a verb: "We went to Paris and I loved it".
OBJECT_NEXT = "to for at in on about with everything something anything".split()
# Words that may start a new clause after "… and I" ("We spoke to John and I
# later called Mary"), so they mark an object only at the end.
OBJECT_END = "tonight today tomorrow yesterday now later too both again".split()
OWNED = """car house phone bag book idea job dog cat jacket keys coat seat money pen laptop umbrella room desk shoes
birthday cooking bone toys name wedding party office mom dad wife husband food bike computer hair clothes number email
address garden kitchen account dinner opinion voice team turn mother father sister brother parents kids son daughter""".split()
# The things of OWNED, without people: "you're mom now" is right.
OWNED_THING = """car house phone bag book idea job dog cat jacket keys coat seat money pen laptop umbrella room desk shoes
birthday name wedding party office food bike computer hair clothes number email address account opinion voice team turn""".split()
# Owners typed as plurals where the possessive is meant: "my sisters car".
OWNERS = [("sisters","sister's"),("brothers","brother's"),("moms","mom's"),("mums","mum's"),("dads","dad's"),
          ("mothers","mother's"),("fathers","father's"),("teachers","teacher's"),("dogs","dog's"),("cats","cat's"),
          ("friends","friend's"),("husbands","husband's"),("parents","parents'"),("neighbors","neighbor's"),
          ("neighbours","neighbour's"),("uncles","uncle's"),("aunts","aunt's"),("cousins","cousin's"),
          ("grandmas","grandma's"),("grandpas","grandpa's"),("bosses","boss's")]
# What an owner's thing is when "my friends X" is a possessive: nouns that
# are not also verbs ("My friends book tickets online" is right).
OWNER_THING = """car idea job jacket keys laptop umbrella birthday wedding computer clothes kitchen
dinner opinion mom dad wife husband sister brother son daughter office""".split()
# Owned things that are also verbs ("book", "house", "name"): a possessive
# only when a verb or the end follows, which an object cannot be.
OWNED_AMBIGUOUS = [w for w in OWNED if w not in OWNER_THING]
OWNER_FOLLOW = "is was are were isn't wasn't has had will would can could looks seems".split()
# Verbs that take two objects: "I gave my friends money" is right.
TWO_OBJECTS = """gave give gives giving bought buy sent send lent lend owe owed paid pay showed show told tell brought bring
get got made make cost costs taught teach offered offer""".split()
# Nouns whose plural is often typed with an apostrophe: "the apple's are".
APOSTROPHE_PLURALS = """apple banana orange cat dog friend brother sister phone car book kid student teacher parent idea photo
picture game ticket egg cookie computer laptop shoe key bag movie song thing customer user employee member girl boy guy""".split()
PROFESSION_COMPOUND = """council president loan loans visa visas body union housing card id athlete assistant practitioner
training friendly teaching nursing studying working driving""".split()
# "What's she doing?", "Where're they going?": a helper already contracted
# onto the question word.
WH_CONTRACTED = """what's how's where's who's why's when's whats hows wheres whos whys there's here's that's
what're where're who're how're why're""".split()
# A singular verb after "X and me": a title or a fragment ("Marley and Me is").
SINGULAR_NEXT = "is was has does isn't wasn't hasn't doesn't".split()
# What follows "too tired" and the like: not a noun ("It is to young people that…").
TOO_NEXT = "to for and now today tonight anyway already again lately right , !".split()
NOT_BE = "am is are was were be been being isn't aren't wasn't weren't will would can could should did does do".split()
CLASSES.update({
  "aux_verb": "am is are was were be been being have has had do does did get got gets said says say think thought know knew mean means meant".split(),
  "profession": PROFESSIONS,
  "mass": MASS,
  "object_lead": OBJECT_LEAD,
  "owned": OWNED,
  "owner_thing": OWNER_THING,
  "owned_ambiguous": OWNED_AMBIGUOUS,
  "owned_thing": OWNED_THING,
  "language": "english french spanish german italian chinese japanese korean hindi arabic russian portuguese dutch".split(),
  "enough_adj": "old young big tall strong good smart fast warm cold rich close safe brave mature experienced qualified long".split(),
  # Not "been": "I've been to hot springs".
  "too_lead": "is was are were it's i'm you're he's she's they're we're that's be".split(),
  # Not words that are verbs too: "the store is to close at 5".
  "too_adj": """tired late early busy much many hot cold expensive far big small hard difficult good young old bad loud
tight soon full heavy short sick lazy scared afraid shy dangerous risky""".split(),
  "best_noun": "student player teacher singer runner driver cook team part thing way choice option".split(),
  "group_noun": "girls guys boys kids women men ladies folks".split(),
  "device": "phone car laptop computer internet wifi app printer tv bus train website screen camera mic charger".split(),
  "room_like": "room house building office classroom kitchen hall car".split(),
  "place_noun": "station airport hotel office house city destination school border village town home".split(),
})
PACK = [
  # Word order in a question: "Where you are going?", "When you will arrive?".
  dict(r("^ {wh} {subject} am|is|are|was|were", "$1 $3 $2", "word_order", WORD_ORDER, rid="q-order-be"),
       question=True, unlessLater=FINITE_BE),
  dict(r("^ what time it|this|that is|was", "$1 $2 $4 $3", "word_order", WORD_ORDER, rid="q-order-time"), question=True),
  dict(r("^ how old|long|far|big|tall|often {subject} am|is|are|was|were", "$1 $2 $4 $3", "word_order", WORD_ORDER, rid="q-order-how"),
       question=True, unlessLater=FINITE_BE),
  dict(r("^ {wh} {subject} will|would|can|could|should|must|might", "$1 $3 $2", "word_order", WORD_ORDER, rid="q-order-modal"),
       question=True),
  dict(r("^ why|how|where|what|when he|she|i|it didn't|don't|doesn't|can't|won't|isn't|wasn't|haven't|hasn't {verb_base}",
         "$1 $3 $2 $4", "word_order", WORD_ORDER, rid="q-order-negative"), question=True),
  # A question reported inside a sentence keeps statement order: "Do you know
  # where the station is?". Only a two-word subject that ends the sentence.
  r("{indirect} where|what|when|who|how is|was|are|were the|my|your|his|her|our|their|this|that {word} $", "$1 $2 $4 $5 $3",
    "word_order", "In a reported question, the verb comes after the subject: “{replacement}”.", rid="indirect-order"),
  r("{indirect} what time is it", "$1 $2 $3 it is", "word_order",
    "In a reported question, the verb comes after the subject: “{replacement}”.", rid="indirect-order-time"),
  # Adverbs of frequency go after "be" and before other verbs.
  # Not "never was" or "always were", which are fine ("I never was good at it").
  dict(r("{subject} always|usually|sometimes|often|rarely|seldom am|is|are", "$1 $3 $2", "word_order",
         "“{3}” goes before words like “{2}”: “{replacement}”.", rid="adverb-after-be"), notBefore=END_MARKS),
  dict(r("{subject} {verb_inflected&!aux_verb} always|usually|never|rarely|seldom", "$1 $3 $2", "word_order",
         "Words like “{3}” go before the verb: “{replacement}”.", rid="adverb-before-verb"),
       notBefore=END_MARKS + ["and", "but", "or", "so", "because", "to"]),
  dict(r("{subject} {verb_base&!aux_verb} always|usually|never|rarely|seldom", "$1 $3 $2", "word_order",
         "Words like “{3}” go before the verb: “{replacement}”.", rid="adverb-before-base"),
       notBefore=END_MARKS + ["and", "but", "or", "so", "because", "to"]),
  r("have|has|had {participle} never|always", "$1 $3 $2", "word_order", "“{3}” goes between “{1}” and “{2}”.", rid="adverb-in-perfect"),
  r("^ never {subject} have|has|had|am|was|will|can|could|would|did|do", "$2 $3 never", "word_order", WORD_ORDER, rid="never-first"),
  r("speak|speaks|spoke|speaking very well {language}", "$1 $4 $2 $3", "word_order", WORD_ORDER, rid="speak-well-language"),
  r("speak|speaks|spoke|speaking well {language}", "$1 $3 $2", "word_order", WORD_ORDER, rid="speak-well-language-short"),
  r("like|love|enjoy|liked|loved|enjoyed|likes|loves|enjoys very much {word} $", "$1 $4 $2 $3", "word_order", WORD_ORDER, rid="like-very-much"),
  r("enough {enough_adj} to", "$2 $1 $3", "word_order", "“Enough” goes after the word it describes: “{replacement}”.", rid="enough-after"),
  r("enough {enough_adj} $", "$2 $1", "word_order", "“Enough” goes after the word it describes: “{replacement}”.", rid="enough-after-end"),
  # Pronoun case in a joined subject or object.
  r("^ {object_pronoun} and i", "${subject:1} and I", "pronoun", "pronoun.subject", rid="him-and-i"),
  *[r(f"^ me and you {{{verb}}}", "You and I $4", "pronoun", "Use the subject forms when they start the sentence: “{replacement}”.",
      rid=f"me-and-you-{verb}") for verb in ("verb_inflected", "verb_base")],
  r("^ me and you are|were|have|had|will|would|can|could|should|did|do|both|always|never", "You and I $4", "pronoun",
    "Use the subject forms when they start the sentence: “{replacement}”.", rid="me-and-you-helper"),
  *[r(f"^ him|her|them and his|her|their|my|our|your {{word}} {{{verb}}}", "${subject:1} and $3 $4 $5", "pronoun", "pronoun.subject",
      rid=f"him-and-his-{verb}") for verb in ("verb_inflected", "verb_base")],
  r("^ him|her|them and his|her|their|my|our|your {word} are|were|have|had|will|would|can|could|should|did|do|both|always|never",
    "${subject:1} and $3 $4 $5", "pronoun", "pronoun.subject", rid="him-and-his-helper"),
  dict(r("^ him|her|them and {name}", "${subject:1} and $3", "pronoun", "pronoun.subject", rid="him-and-name"), notBefore=END_MARKS + SINGULAR_NEXT),
  *[r(f"^ me and my|his|her|our|their|your {{word}} {{{verb}}}", "$3 $4 and I $5", "pronoun",
      "Use “I” when it is part of the subject, and put yourself last: “{replacement}”.", rid=f"me-and-my-{verb}")
    for verb in ("verb_inflected", "verb_base")],
  *[r(f"^ me and the {{word}} {{{verb}}}", "The $4 and I $5", "pronoun",
      "Use “I” when it is part of the subject, and put yourself last: “{replacement}”.", rid=f"me-and-the-{verb}")
    for verb in ("verb_inflected", "verb_base")],
  dict(r("^ {name&!object_pronoun} and me", "$1 and I", "pronoun", "pronoun.subject", rid="name-and-me"), notBefore=END_MARKS + SINGULAR_NEXT),
  dict(r("^ my|his|her|our|their|your {word} and me", "$1 $2 and I", "pronoun", "pronoun.subject", rid="my-x-and-me"), notBefore=END_MARKS + SINGULAR_NEXT),
  r("{object_lead} {name} and|or i $", "$1 $2 $3 me", "pronoun", "pronoun.object", rid="name-and-i-object-end"),
  r("{object_lead} {name} and|or i " + "|".join(OBJECT_NEXT), "$1 $2 $3 me $5", "pronoun", "pronoun.object", rid="name-and-i-object"),
  r("{object_lead} {name} and|or i " + "|".join(OBJECT_END) + " $", "$1 $2 $3 me $5", "pronoun", "pronoun.object",
    rid="name-and-i-object-time"),
  r("{object_lead} my|his|her|our|their|your {word} and|or i $", "$1 $2 $3 $4 me", "pronoun", "pronoun.object", rid="my-x-and-i-object-end"),
  r("{object_lead} my|his|her|our|their|your {word} and|or i " + "|".join(OBJECT_NEXT), "$1 $2 $3 $4 me $6", "pronoun", "pronoun.object",
    rid="my-x-and-i-object"),
  r("{object_lead} my|his|her|our|their|your {word} and|or i " + "|".join(OBJECT_END) + " $", "$1 $2 $3 $4 me $6", "pronoun",
    "pronoun.object", rid="my-x-and-i-object-time"),
  r("^ us {group_noun}", "We $2", "pronoun", "pronoun.subject", rid="us-girls"),
  # Countable and uncountable.
  dict(r("too|so|how much {plural_count}", "$1 many $3", "word_choice", "“Many” is for things you can count, like “{3}”.", rid="much-many"),
       notAfter=["thanks", "thank", "you"]),
  r("has|have|had|got much {plural_count}", "$1 many $3", "word_choice", "“Many” is for things you can count, like “{3}”.", rid="has-much-many"),
  r("many {mass} $", "much $2", "word_choice", "“Much” is for amounts you can't count, like “{2}”.", rid="many-much-end"),
  r("many {mass} " + "|".join(MASS_NEXT), "much $2 $3", "word_choice", "“Much” is for amounts you can't count, like “{2}”.", rid="many-much"),
  r("a few {mass} $", "a little $3", "word_choice", "“A little” is for amounts you can't count, like “{3}”.", rid="few-little-end"),
  r("a few {mass} " + "|".join(MASS_NEXT), "a little $3 $4", "word_choice", "“A little” is for amounts you can't count, like “{3}”.", rid="few-little"),
  r("of|some|any|much|more researches", "$1 research", "noun_number", "noun_number.uncountable", rid="researches"),
  # Comparisons.
  r("badder|worser than", "worse $2", "word_choice", "The comparative of “bad” is “worse”.", rid="badder"),
  dict(r("badder|worser $", "worse", "word_choice", "The comparative of “bad” is “worse”.", rid="badder-end"),
       after="is are was were be been even much way getting get got".split()),
  r("gooder", "better", "word_choice", "The comparative of “good” is “better”.", rid="gooder"),
  r("bestest", "best", "word_choice", "“Best” is already the most; “bestest” isn't needed.", rid="bestest"),
  r("more {comparative_er} now|today|lately|already|nowadays|online", "$2 $3", "comparison", rid="more-comparative-adverb"),
  # Confusables in contexts the model leaves alone.
  r("{neg_do_modal} loose", "$1 lose", "confused_words", rid="dont-loose"),
  r("{modal} loose the|my|your|his|her|our|their|it|them|him|me|us|weight|money|time|track|interest|everything|a|this|that",
    "$1 lose $3", "confused_words", rid="will-loose"),
  r("{modal} loose $", "$1 lose", "confused_words", rid="will-loose-end"),
  dict(r("to loose", "to lose", "confused_words", rid="to-loose"),
       after="want wants wanted going gonna need needs afford hate try tried trying not able".split()),
  r("{neg_do_modal} effect {object_any}", "$1 affect $3", "confused_words", rid="doesnt-effect"),
  r("{modal} effect {object_any}", "$1 affect $3", "confused_words", rid="will-effect"),
  r("i|he|she|we|they past the|my|his|her|their|our|your|it|me|him|them|us|this|that|a", "$1 passed $3", "confused_words", rid="past-passed"),
  r("want|wants|wanted|need|needs|needed|going|went|try|tried|forgot|remember|decided|able|afford|plan|planning to by",
    "$1 $2 buy", "confused_words", rid="to-by"),
  r("wanna|gonna by", "$1 buy", "confused_words", rid="wanna-by"),
  r("can|could|did|do|didn't|don't|can't|couldn't i|you|we|they|he|she here me|us|them|him|her|that|it|this|what|the",
    "$1 $2 hear $4", "confused_words", rid="you-here-me"),
  r("don't|doesn't|didn't no", "$1 know", "confused_words", rid="dont-no"),
  r("know|knows|wonder|wondering|sure|ask|asked|decide|decided|matter|unsure weather he|she|it|i|we|they|you|or|to",
    "$1 whether $3", "confused_words", rid="know-weather"),
  r("weather or not", "whether or not", "confused_words", rid="weather-or-not"),
  r("we|they where", "$1 were", "confused_words", rid="we-where"),
  dict(r("^ me to $", "Me too", "confused_words", rid="me-to"), notBefore=["?"]),
  dict(r("love|miss|thank|thanks you to $", "$1 $2 too", "confused_words", rid="you-to"), notBefore=["?"],
       notAfter="i'd we'd he'd she'd they'd you'd id wed would".split()),
  r("{too_lead} to {too_adj} $", "$1 too $3", "confused_words", rid="to-too-end"),
  r("{too_lead} to {too_adj} " + "|".join(TOO_NEXT), "$1 too $3 $4", "confused_words", rid="to-too"),
  r("^ there {owned_thing}", "Their $2", "confused_words", rid="there-car"),
  # Not "stood there, phone in hand": only verbs that take the thing as their object.
  r("lost|found|took|forgot|sold|bought|washed|fixed|broke|borrowed|stole|parked|drove|used|cleaned|lose|find|take|forget|sell|buy|wash|fix|borrow|park|drive|use|clean there {owned_thing}",
    "$1 their $3", "confused_words", rid="lost-there-keys"),
  # Not "You're number one", "You're team captain": only before a verb, or at the end after a verb or preposition.
  r("you're {owned_thing} " + "|".join(OWNER_FOLLOW), "your $2 $3", "confused_words", rid="youre-car"),
  dict(r("you're {owned_thing} $", "your $2", "confused_words", rid="youre-car-end"),
       after="in on at with for from to of about take took get got use used love like need see saw found lost bring brought".split()),
  r("^ is|was that|this you're {owned_thing}", "$1 $2 your $4", "confused_words", rid="is-that-youre-car"),
  # Apostrophes: possessives typed as plurals, plurals typed as possessives.
  r("childrens {owned}", "children's $2", "apostrophe", rid="childrens-owned"),
  r("^ lets go|get|do|see|talk|meet|try|just|not|make|eat|play|have|find|start|keep|grab|hang|call|wait|chat|catch|move|take|say|think|focus|be|celebrate|check|order|watch|hope",
    "Let's $2", "apostrophe", rid="lets", bare_forms=False),
  *[dict(r(f"the|my|your|his|her|our|their {pl} {{owner_thing}}", f"$1 {poss} $3", "apostrophe", rid=f"owner-{pl}", bare_forms=False),
         notAfter=TWO_OBJECTS, notBefore=CLASSES["object_any"] + ["pool", "pools", "pooling"])
    for pl, poss in OWNERS],
  *[dict(r(f"the|my|your|his|her|our|their {pl} {{owned_ambiguous}} " + "|".join(OWNER_FOLLOW), f"$1 {poss} $3 $4", "apostrophe",
           rid=f"owner-{pl}-verb", bare_forms=False), notAfter=TWO_OBJECTS)
    for pl, poss in OWNERS],
  *[dict(r(f"the|my|your|his|her|our|their {pl} {{owned_ambiguous}} $", f"$1 {poss} $3", "apostrophe",
           rid=f"owner-{pl}-end", bare_forms=False), notAfter=TWO_OBJECTS)
    for pl, poss in OWNERS],
  *[r(f"the|my|your|his|her|our|their|these|those|some|all|many {n}'s are|were|aren't|weren't", f"$1 {n}s $3", "apostrophe",
      "A plural takes no apostrophe: “{replacement}”.", rid=f"plural-apostrophe-{n}", bare_forms=False)
    for n in APOSTROPHE_PLURALS],
  *[r(f"{{count}} {n}'s", f"$1 {n}s", "apostrophe", "A plural takes no apostrophe: “{replacement}”.",
      rid=f"count-apostrophe-{n}", bare_forms=False)
    for n in APOSTROPHE_PLURALS],
  # A missing "be" or "have".
  # As typed text writes them: "I'm going", "she's been" (typed_en.jsonl).
  *[dict(r(f"{p} {{verb_ing&!be}}", f"{c} $2", "missing_word", MISSING_BE, rid=f"{p}-going"), notAfter=NOT_BE + WH + JOINED + WH_CONTRACTED)
    for p, c in (("i", "I'm"), ("he", "he's"), ("she", "she's"), ("we", "we're"), ("they", "they're"))],
  *[dict(r(f"{p} been", f"{c} been", "missing_word", "It looks like “has” is missing: “{replacement}”.", rid=f"{p}-has-been"),
         notAfter=JOINED + CLASSES["have_aux"] + CLASSES["modal"] + WH + WH_CONTRACTED)
    for p, c in (("he", "he's"), ("she", "she's"), ("it", "it's"))],
  *[dict(r(f"{p} not here|there|home|ready|sure|happy|available|coming|going|working|feeling|well|okay|ok|done|good|bad|true|right",
           f"{c} not $3", "missing_word", MISSING_BE, rid=f"{p}-not-here"), notAfter=NOT_BE + WH + JOINED + WH_CONTRACTED)
    for p, c in (("he", "he's"), ("she", "she's"), ("it", "it's"))],
  dict(r("my|the|this|our|your {device} not {verb_ing}", "$1 $2 is not $4", "missing_word", "missing_word.verb", rid="phone-not-working"),
       notAfter=NOT_BE + WH + WH_CONTRACTED),
  # Not "She a doctor? No way.": a question without its verb is casual, not a mistake.
  *[dict(r(f"^ {p} a|an", f"{c} $2", "missing_word", MISSING_BE, rid=f"{p}-a"), unlessLater=["?"])
    for p, c in (("he", "he's"), ("she", "she's"))],
  # Prepositions.
  dict(r("born at {year}", "$1 in $3", "preposition", "Use “in” with a year.", rid="born-in"), notBefore=["am", "pm", "o'clock"]),
  r("angry|mad on me|him|her|us|them|you", "$1 with $3", "preposition", "You are angry “with” someone.", rid="angry-with"),
  r("congratulations|congrats for", "$1 on", "preposition", "It's congratulations “on” something.", rid="congratulations-on"),
  dict(r("wait|waiting|waited|waits {object_any}", "$1 for $2", "preposition", "You wait “for” someone.", rid="wait-for"),
       notBefore="out to for know said mean guys all two both turn turns".split()),
  r("responsible of", "$1 for", "preposition", "You are responsible “for” something.", rid="responsible-for"),
  r("enter|entered|entering|enters in the|a|my|his|her|our|their {room_like}", "$1 $3 $4", "preposition",
    "You “enter” a place; “in” isn't needed.", rid="enter-in"),
  r("reach|reached|reaching|reaches to the|my|his|her|our|their {place_noun}", "$1 $3 $4", "preposition",
    "You “reach” a place; “to” isn't needed.", rid="reach-to"),
  r("consist|consists|consisted|consisting from", "$1 of", "preposition", "Something consists “of” its parts.", rid="consist-of"),
  r("look|looks|looked|looking forward for", "$1 $2 to", "preposition", "You look forward “to” something.", rid="forward-to"),
  # Articles.
  # Not before another noun: "I was student president", "she's nurse practitioner".
  *[dict(r(lead + f" {{profession&{sound}}}", f"{refs} {art} ${n}", "article", "article.missing", rid=f"{rid}-{art}-profession"),
         notBefore=PROFESSION_COMPOUND + ["and", "of"])
    for lead, refs, n, rid in (("i|he|she|you am|is|are|was|were", "$1 $2", 3, "is"), ("i'm|he's|she's|you're", "$1", 2, "contraction"))
    for sound, art in (("consonant_sound", "a"), ("vowel_sound", "an"))],
  r("is|was|are|were {superlative} {best_noun}", "$1 the $2 $3", "article", "article.missing", rid="the-best"),
  dict(r("close|open|lock|shut|closed|opened|locked door|window|gate", "$1 the $2", "article", "article.missing", rid="close-the-door"),
       notAfter="a an the this that my your his her our their".split(), notBefore="policy policies meeting meetings session".split()),
  r("go|goes|going|went to the bed early|late|now|tonight|soon|after|before|at", "$1 $2 $4 $5", "article", "article.extra", rid="to-bed"),
  r("go|goes|going|went to the bed $", "$1 $2 $4", "article", "article.extra", rid="to-bed-end"),
]
RULES[0:0] = PACK
APOSTROPHES += [("todays","today's"),("tomorrows","tomorrow's"),("everyones","everyone's"),("someones","someone's"),
                ("anyones","anyone's"),("nobodys","nobody's"),("companys","company's")]
RULES += [dict(r(w, w[0].upper() + w[1:], "capitalization", "capitalization.proper", rid="cap-" + w, bare_forms=False), notAfter=["#", "@", "/"]) for w in PROPER]
RULES += [r(a, b, "spelling", rid="spell-"+a) for a, b in SPELLING]
RULES += [r(a, b, "apostrophe", rid="apos-"+a) for a, b in APOSTROPHES if a != b]
# Both are in the spelling dictionary, so nothing else catches "I cant come".
for _bare, _full in (("cant", "can't"), ("wont", "won't")):
    RULES += [
        r(f"{{subject}} {_bare}", f"$1 {_full}", "apostrophe", rid=f"apos-{_bare}-subject", bare_forms=False),
        r(f"{_bare} {{verb_base}}", f"{_full} $2", "apostrophe", rid=f"apos-{_bare}-verb", bare_forms=False),
    ]
RULES += [r(w, w[0].upper() + w[1:], "capitalization", "capitalization.i", rid="cap-" + w.replace("'", ""), bare_forms=False) for w in ["i", "i'm", "i've", "i'll", "i'd"]]
# Clarity
RULES += [r(a, b, "wordiness", "wordiness.remove" if b == "" else None, rid="wordy-"+a.replace(" ","-")) for a, b in WORDY]
RULES += [r(a, b, "redundancy", rid="redundant-"+a.replace(" ","-").lower()) for a, b in REDUNDANT]
RULES += [r("{be} {participle} by", None, "passive_voice", rid="passive-by")]
# Engagement
for w, s in INTENSIFIED:
    RULES.append(r(f"very|really {w}", s, "intensifier", rid=f"intensifier-{w}"))
# Delivery
RULES += [r(a, b, "hedging", "hedging.remove" if b == "" else None, rid="hedge-"+a.replace(" ","-").replace(",","").replace("'","").lower()) for a, b in HEDGES]

TONES = [
  {"id":"friendly","label":"Friendly","emoji":"😊","words":"thanks thank glad happy hope hi hey hello cheers love great awesome lovely wonderful nice welcome enjoy fun".split(),"phrases":["have a great","see you","talk soon","hope you","take care"]},
  {"id":"appreciative","label":"Appreciative","emoji":"🙏","words":"thanks thank grateful appreciate appreciated appreciation thankful".split(),"phrases":["thank you","many thanks","much appreciated","means a lot"]},
  {"id":"confident","label":"Confident","emoji":"🤝","words":"will definitely certainly sure confident clearly absolutely guarantee committed".split(),"phrases":["i'm sure","i am sure","i'm confident","i know","we will","i will"]},
  {"id":"tentative","label":"Tentative","emoji":"🤔","words":"maybe perhaps possibly might guess probably somewhat unsure".split(),"phrases":["i think","i guess","sort of","kind of","not sure","i was wondering","just wanted","if that makes sense","i could be wrong"]},
  {"id":"formal","label":"Formal","emoji":"🎩","words":"regards sincerely furthermore therefore however kindly hereby pursuant accordingly dear respectfully".split(),"phrases":["please find","i would like to","thank you for your","best regards","kind regards","to whom it may concern"]},
  {"id":"informal","label":"Informal","emoji":"✌️","words":"hey yeah yep nope gonna wanna lol omg btw tbh cool kinda sorta yo dude ok okay haha".split(),"phrases":["what's up","no worries","sounds good"]},
  {"id":"excited","label":"Excited","emoji":"🎉","words":"excited amazing awesome thrilled wow yay incredible fantastic".split(),"phrases":["can't wait","so excited","so happy"]},
  {"id":"apologetic","label":"Apologetic","emoji":"😔","words":"sorry apologize apologies apologise regret unfortunately".split(),"phrases":["my bad","my fault","i'm sorry","i am sorry","sorry for"]},
  {"id":"urgent","label":"Urgent","emoji":"⏰","words":"urgent asap immediately now deadline quickly critical emergency".split(),"phrases":["as soon as possible","right away","by today","end of day","time sensitive"]},
  {"id":"concerned","label":"Concerned","emoji":"😟","words":"worried concerned concern afraid unsure anxious nervous risk issue problem".split(),"phrases":["i'm worried","not sure if","i'm afraid"]},
  {"id":"frustrated","label":"Frustrated","emoji":"😤","words":"frustrated annoyed annoying unacceptable ridiculous disappointed angry upset again still".split(),"phrases":["this is the","once again","still not","not happy","fed up"]},
  {"id":"curious","label":"Curious","emoji":"🧐","words":"wonder curious why how what".split(),"phrases":["i wonder","do you know","any idea","could you tell"]},
]

doc = {
  "about": "Generated by tools/writing-rules/build_rules.py; edit that, not this. The rules and tables behind Writing check (English): kinds and messages, word tables, rules and the tone lexicon. Read by android/.../writing/ and ios/VocaPhoneShared/Writing/, tested by assets/grammar/writing_fixtures.json.",
  "version": 1,
  "kinds": {k: {"category": c, "title": t, "mechanical": m, "message": msg} for k,(c,t,m,msg) in KINDS.items()},
  "messages": MESSAGES,
  "glosses": GLOSSES,
  "confusions": CONFUSION_SETS,
  "pronouns": PRONOUNS,
  "articles": ["a","an","the"],
  "prepositions": "about above across after against along around at before behind below beside between by down during for from in inside into near of off on onto out over past since through till to toward towards under until up upon with within without".split(),
  "determiners": "a an the this that these those my your his her its our their one two three four five six seven eight nine ten many few several some both each every all no any".split(),
  "stopwords": "a an the and or but if so of to in on at by for with from as is are was were be been am i you he she it we they me him her us them my your his its our their this that these those there here not no do does did have has had will would can could should just very really then than also too what which who when where why how all any some more most other into over out up down about after before".split(),
  "verbs": sorted(set(VERBS)),
  "irregularVerbs": [list(t) for t in IRREGULAR],
  "classes": CLASSES,
  "rules": RULES,
  "tone": {"minimumCharacters": 90, "minimumScore": 4, "tones": TONES},
  "readability": {"wordsPerMinuteReading": 238, "wordsPerMinuteSpeaking": 150, "longSentenceWords": 40, "overusedWordCount": 3, "overusedWindowWords": 120},
  "score": {"weights": {"correctness": 4.0, "clarity": 2.0, "engagement": 1.0, "delivery": 1.0}, "minimumWords": 50},
}

def dump(d):
    # One rule per line, the rest pretty: diffable by hand.
    head = dict(d); rules = head.pop("rules")
    lines = json.dumps(head, ensure_ascii=False, indent=1).rstrip("}").rstrip().rstrip("\n")
    body = ",\n".join("  " + json.dumps(x, ensure_ascii=False) for x in rules)
    return lines + ',\n "rules": [\n' + body + "\n ]\n}\n"

ids=[x["id"] for x in RULES]
dupes={i for i in ids if ids.count(i)>1}
assert not dupes, dupes
known=set(CLASSES)|{"verb_base","verb_inflected","verb_ing","simple_past","participle","name","word","same","number","year","clock_time","vowel_sound","consonant_sound"}
import re as _re
for x in RULES:
    for c in _re.findall(r"\{(\w+)\}", x["match"]):
        assert c in known, (x["id"], c)
out = Path(__file__).resolve().parents[2] / "assets" / "keyboard" / "writing-rules.json"
text = dump(doc)
json.loads(text)
if "--check" in sys.argv:
    if not out.exists() or out.read_text() != text:
        sys.exit(f"{out} is stale; run tools/writing-rules/build_rules.py")
    print(f"{out.name} is current ({len(RULES)} rules)")
else:
    out.write_text(text)
    print(len(RULES), "rules", len(text), "bytes")
