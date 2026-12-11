// ignore: unused_import
import 'package:intl/intl.dart' as intl;
import 'app_localizations.dart';

// ignore_for_file: type=lint

/// The translations for Portuguese (`pt`).
class AppLocalizationsPt extends AppLocalizations {
  AppLocalizationsPt([String locale = 'pt']) : super(locale);

  @override
  String get appTitle => 'Singbook';

  @override
  String get aboutDescription =>
      'Letras, acordes e listas de músicas num só lugar, prontas para os ensaios, o palco e qualquer lugar onde toque.';

  @override
  String get aboutMadeForSinging => 'Cada música, pronta.';

  @override
  String get aboutDetails =>
      'Pesquise nas fontes disponíveis e compare letras, acordes, marcadores de tempo e detalhes da gravação antes de guardar a versão que quer tocar. A disponibilidade varia conforme a música e o serviço.';

  @override
  String get aboutFindTitle => 'Encontre a versão certa';

  @override
  String get aboutKeepTitle => 'Crie a sua biblioteca';

  @override
  String get aboutKeepDetails =>
      'Edite e transponha músicas, mantenha-as na biblioteca local para as usar offline e partilhe ficheiros ChordPro portáteis. A sincronização opcional com o Google Drive usa uma pasta privada da app na sua conta Google. Também pode tocar em «Sincronizar agora» para atualizar os seus dispositivos.';

  @override
  String get aboutPlayTitle => 'Leve a sua lista de músicas para o palco';

  @override
  String get aboutPlayDetails =>
      'Organize músicas em listas, escolha o tom de cada uma e partilhe listas OpenSong. Ajuste o tamanho do texto no leitor, ative a deslocação automática das letras e imprima PDFs das músicas. O Singbook não transmite nem reproduz áudio.';

  @override
  String get aboutPrivacyTitle => 'Gratuito e com prioridade local';

  @override
  String get aboutPrivacyDetails =>
      'O Singbook é gratuito, sem anúncios, análises ou compras na app. A biblioteca guardada fica no seu dispositivo; a sincronização opcional usa o seu Google Drive. Os resultados online vêm diretamente de serviços independentes de terceiros e podem estar indisponíveis ou protegidos por direitos de autor. O Singbook não aloja esses conteúdos.';

  @override
  String get aboutWebsite => 'Site do Singbook';

  @override
  String get aboutSourceCode => 'Código-fonte no GitHub';

  @override
  String get aboutPublisher => 'Por Freevia';

  @override
  String aboutLanguages(int count) {
    return 'Idiomas da app: $count';
  }

  @override
  String get aboutSupport => 'Suporte e comentários';

  @override
  String get menuTypeNewSong => 'Escrever uma nova canção';

  @override
  String appVersion(String version) {
    return 'Versão $version';
  }

  @override
  String get navHome => 'Início';

  @override
  String get navSongs => 'Músicas';

  @override
  String get navSetlists => 'Listas de músicas';

  @override
  String get navSettings => 'Configurações';

  @override
  String get navSettingsCompact => 'Configurações';

  @override
  String get navSearch => 'Pesquisar';

  @override
  String get navBack => 'Voltar';

  @override
  String get appExitBackAgain => 'Prima Voltar novamente para sair';

  @override
  String get navClose => 'Fechar';

  @override
  String get navMore => 'Mais ações';

  @override
  String get actionCancel => 'Cancelar';

  @override
  String get actionSave => 'Salvar';

  @override
  String get actionDone => 'Concluído';

  @override
  String get actionEdit => 'Editar';

  @override
  String get actionDelete => 'Excluir';

  @override
  String get actionShare => 'Compartilhar';

  @override
  String get actionPrint => 'Imprimir';

  @override
  String get actionCopy => 'Copiar';

  @override
  String get actionClear => 'Limpar';

  @override
  String get actionRetry => 'Tentar novamente';

  @override
  String get actionRefresh => 'Atualizar';

  @override
  String get actionImport => 'Importar';

  @override
  String get actionExport => 'Exportar';

  @override
  String get actionExpand => 'Expandir';

  @override
  String get actionCollapse => 'Recolher';

  @override
  String get actionAdd => 'Adicionar';

  @override
  String get actionCreate => 'Criar';

  @override
  String get actionRemove => 'Remover';

  @override
  String get actionDuplicate => 'Duplicar';

  @override
  String get actionMoveUp => 'Mover para cima';

  @override
  String get actionMoveDown => 'Mover para baixo';

  @override
  String get actionPrevious => 'Anterior';

  @override
  String get actionNext => 'Próxima';

  @override
  String get searchHint => 'Pesquise músicas, artistas ou letras';

  @override
  String get searchCatalogHint => 'Pesquise uma música ou um artista';

  @override
  String get searchChangeSong => 'Alterar música';

  @override
  String get searchSelectedPreview => 'Pré-visualização selecionada';

  @override
  String get searchSubmit => 'Pesquisar';

  @override
  String get searchFilters => 'Opções de pesquisa';

  @override
  String get searchFiltersShow => 'Mostrar opções de pesquisa';

  @override
  String get searchFiltersHide => 'Ocultar opções de pesquisa';

  @override
  String get searchFilterArtist => 'Artista';

  @override
  String get searchFilterTitle => 'Título da música';

  @override
  String get searchFilterLyrics => 'Letras';

  @override
  String get searchFilterChords => 'Com acordes';

  @override
  String get searchFilterTimed => 'Letras sincronizadas';

  @override
  String get searchFilterLanguage => 'Idioma';

  @override
  String get searchFilterAll => 'Qualquer';

  @override
  String get searchAutocompleteLabel => 'Sugestões';

  @override
  String searchResultCount(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count resultados',
      one: '1 resultado',
      zero: 'Nenhum resultado',
    );
    return '$_temp0';
  }

  @override
  String get searchEmptyQuery =>
      'Digite uma música, um artista ou um trecho da letra para pesquisar.';

  @override
  String get searchCatalogEmptyQuery =>
      'Digite uma música ou um artista para pesquisar.';

  @override
  String get searchNoResults =>
      'Nenhuma música encontrada. Tente outra pesquisa.';

  @override
  String get searchLoading => 'Pesquisando músicas…';

  @override
  String get searchError => 'Não foi possível concluir a pesquisa.';

  @override
  String get searchOnlineTab => 'Online';

  @override
  String get searchRecentTab => 'Recentes';

  @override
  String get searchFavoritesTab => 'Favoritas';

  @override
  String get searchSuggested => 'Correspondência sugerida';

  @override
  String get searchAlternatives => 'Outras correspondências';

  @override
  String get searchCompare => 'Comparar versões';

  @override
  String get searchChooseVersion => 'Escolher esta versão';

  @override
  String get searchFullPreview => 'Pré-visualização completa';

  @override
  String get searchArrangementNotes => 'Notas sobre o arranjo';

  @override
  String get searchOpenLyrics => 'Abrir letra';

  @override
  String get searchContributions => 'Fontes utilizadas';

  @override
  String get searchVersionChecking => 'A verificar esta versão…';

  @override
  String get searchVersionUnavailable =>
      'Não é possível usar esta versão. Escolha outra.';

  @override
  String get searchPreviewUnavailable =>
      'Pré-visualização da letra indisponível.';

  @override
  String get searchSongMatch => 'Correspondência de música';

  @override
  String get searchRecordingMatch => 'Correspondência de gravação';

  @override
  String get searchMatchUnverified => 'Gravação não verificada';

  @override
  String get searchMatchExact => 'Correspondência exata da gravação';

  @override
  String get searchMatchPossible => 'Possível correspondência';

  @override
  String get searchAvailability => 'Disponibilidade';

  @override
  String get searchLyricsAvailable => 'Letra disponível';

  @override
  String get searchLyricsUnavailable => 'Letra indisponível';

  @override
  String get searchChordsAvailable => 'Acordes disponíveis';

  @override
  String get searchChordsUnavailable => 'Sem acordes';

  @override
  String get searchTimingAvailable => 'Sincronização disponível';

  @override
  String get searchTimingUnavailable => 'Sem sincronização';

  @override
  String get searchDurationUnknown => 'Duração desconhecida';

  @override
  String searchRating(String rating) {
    return 'Avaliação $rating';
  }

  @override
  String get searchSourceLabel => 'Fonte';

  @override
  String get searchPreferredSourceLabel => 'Fonte preferida';

  @override
  String get searchPreferredSourceHint =>
      'Os resultados também podem vir de outras fontes de pesquisa ativadas.';

  @override
  String get searchMetadata => 'Detalhes da música';

  @override
  String get searchAlbum => 'Álbum';

  @override
  String get searchArtist => 'Artista';

  @override
  String get searchYear => 'Ano';

  @override
  String get searchLanguage => 'Idioma';

  @override
  String get searchViewVersions => 'Ver versões';

  @override
  String get searchSaved => 'Música salva na sua biblioteca.';

  @override
  String get searchSaveOpenLyrics => 'Guardar e abrir a letra';

  @override
  String get searchOtherResults => 'Outros resultados';

  @override
  String get searchSaveFailed => 'Não foi possível salvar esta música.';

  @override
  String get homeRecentSongs => 'Músicas recentes';

  @override
  String get homeRecentlyPlayed => 'Reproduzidas recentemente';

  @override
  String get homeFavorites => 'Favoritas';

  @override
  String get homeHistory => 'Histórico';

  @override
  String get homeHistoryClear => 'Limpar histórico';

  @override
  String get homeHistoryCleared => 'Histórico limpo.';

  @override
  String get homeHistoryEmpty => 'As músicas que você abrir aparecerão aqui.';

  @override
  String get homeFavoritesEmpty =>
      'Suas músicas e listas favoritas aparecerão aqui.';

  @override
  String homeItemsShownCount(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count itens exibidos',
      one: '1 item exibido',
      zero: '0 itens exibidos',
    );
    return '$_temp0';
  }

  @override
  String get homeRecentEmpty =>
      'Suas músicas e listas recentes aparecerão aqui.';

  @override
  String get homeTimelineLabel => 'Linha do tempo do histórico';

  @override
  String homeTimelineDate(String date) {
    return '$date';
  }

  @override
  String get homeAllHistory => 'Todo o histórico';

  @override
  String get homeShowFavorites => 'Mostrar favoritas';

  @override
  String get homeShowRecent => 'Mostrar recentes';

  @override
  String get songsTitle => 'Músicas';

  @override
  String get songsEmpty => 'Suas músicas aparecerão aqui.';

  @override
  String get songsEmptySearch => 'Nenhuma música corresponde à sua pesquisa.';

  @override
  String get songsAdd => 'Adicionar música';

  @override
  String get songsSortAlphabetical => 'Ordenar em ordem alfabética';

  @override
  String get songsAlphabetNavigation => 'Índice de músicas';

  @override
  String songsUsageCount(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count vezes',
      one: 'uma vez',
      zero: 'nunca',
    );
    return 'Aberta $_temp0';
  }

  @override
  String get songFavoriteAdd => 'Adicionar às favoritas';

  @override
  String get songFavoriteRemove => 'Remover das favoritas';

  @override
  String get songMenuLabel => 'Ações da música';

  @override
  String get songInfo => 'Detalhes da música';

  @override
  String get setlistMenuLabel => 'Ações da lista';

  @override
  String get songAddToSetlist => 'Adicionar à lista';

  @override
  String get songCopyChordPro => 'Copiar ChordPro';

  @override
  String get songDeleteConfirmTitle => 'Excluir música?';

  @override
  String get songDeleteConfirmMessage =>
      'Esta música será removida da sua biblioteca.';

  @override
  String get songDeleted => 'Música excluída.';

  @override
  String get setlistsTitle => 'Listas de músicas';

  @override
  String get setlistsEmpty =>
      'Crie uma lista para seu próximo ensaio ou apresentação.';

  @override
  String get setlistsEmptySearch => 'Nenhuma lista corresponde à sua pesquisa.';

  @override
  String get setlistCreate => 'Nova lista de músicas';

  @override
  String get setlistNameHint => 'Nome da lista';

  @override
  String get setlistNotes => 'Anotações';

  @override
  String get setlistEntryOverride => 'Tom e capotraste específicos da música';

  @override
  String setlistSongsCount(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count músicas',
      one: '1 música',
      zero: 'Nenhuma música',
    );
    return '$_temp0';
  }

  @override
  String setlistDuration(String duration) {
    return '$duration';
  }

  @override
  String setlistDurationPartial(String duration) {
    return 'Pelo menos $duration';
  }

  @override
  String get setlistDurationUnknown => 'Duração desconhecida';

  @override
  String setlistActivity(String date) {
    return 'Última atividade: $date';
  }

  @override
  String setlistActivityCreated(String date) {
    return 'Criada em $date';
  }

  @override
  String setlistActivityEdited(String date) {
    return 'Editada em $date';
  }

  @override
  String setlistActivityUsed(String date) {
    return 'Reproduzida pela última vez em $date';
  }

  @override
  String get setlistSongsEmpty => 'Esta lista ainda não tem músicas.';

  @override
  String get setlistAddSongs => 'Adicionar músicas';

  @override
  String get setlistReorder => 'Reordenar músicas';

  @override
  String setlistMoveSongUp(String song) {
    return 'Mover $song para cima';
  }

  @override
  String setlistMoveSongDown(String song) {
    return 'Mover $song para baixo';
  }

  @override
  String setlistRemoveSong(String song) {
    return 'Remover $song da lista';
  }

  @override
  String get setlistDuplicate => 'Duplicar lista';

  @override
  String get setlistFavoriteAdd => 'Adicionar lista às favoritas';

  @override
  String get setlistFavoriteRemove => 'Remover lista das favoritas';

  @override
  String get setlistShare => 'Compartilhar como OpenSong';

  @override
  String get setlistSharePdf => 'Compartilhar como PDF';

  @override
  String get setlistPrint => 'Imprimir';

  @override
  String get setlistDeleteConfirmTitle => 'Excluir lista?';

  @override
  String get setlistDeleteConfirmMessage =>
      'A lista será removida. As músicas da sua biblioteca serão mantidas.';

  @override
  String get setlistDeleted => 'Lista excluída.';

  @override
  String get readerTitle => 'Letras';

  @override
  String get readerNoLyrics => 'Nenhuma letra foi adicionada ainda.';

  @override
  String get readerShowChords => 'Mostrar acordes';

  @override
  String get readerHideChords => 'Ocultar acordes';

  @override
  String get readerTranspose => 'Transpor acordes';

  @override
  String readerTransposeSemitones(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count semitons',
      one: '1 semitom',
      zero: '0 semitons',
    );
    return 'Transpor $_temp0';
  }

  @override
  String get readerSaved => 'Guardado';

  @override
  String get readerEdit => 'Editar letras e detalhes';

  @override
  String get playerPlay => 'Reproduzir';

  @override
  String get playerPause => 'Pausar';

  @override
  String get playerResume => 'Retomar rolagem das letras';

  @override
  String get playerSeek => 'Posição da reprodução';

  @override
  String playerElapsed(String time) {
    return 'Tempo decorrido: $time';
  }

  @override
  String playerRemaining(String time) {
    return 'Tempo restante: $time';
  }

  @override
  String get playerTimingMode => 'Modo de rolagem';

  @override
  String get playerTimedLyrics => 'Letras sincronizadas';

  @override
  String get playerStartScroll => 'Iniciar deslocamento automático';

  @override
  String get playerEstimatedPace => 'Ritmo estimado';

  @override
  String get playerScrollSpeed => 'Velocidade de deslocamento';

  @override
  String playerEstimatedDuration(String time) {
    return 'Duração estimada: $time';
  }

  @override
  String get playerLyricsOnly => 'Deslocamento da letra · sem áudio';

  @override
  String get playerManualScroll => 'Rolagem manual';

  @override
  String get playerTimingStatusReady =>
      'As letras acompanharão a sincronização disponível.';

  @override
  String get playerTimingStatusEstimated =>
      'A velocidade da rolagem é estimada com base na duração da música.';

  @override
  String get playerTimingStatusManual => 'Role as letras manualmente.';

  @override
  String get playerTimingStatusUnavailable =>
      'A rolagem sincronizada não está disponível para esta música.';

  @override
  String get playerDurationUnknown =>
      'Adicione a duração da música para usar a rolagem estimada.';

  @override
  String get playerProgressLabel => 'Progresso da música';

  @override
  String get playerCurrentSection => 'Seção atual';

  @override
  String get playerPreviousSection => 'Seção anterior';

  @override
  String get playerNextSection => 'Próxima seção';

  @override
  String get playerPreviousSectionSong =>
      'Seção anterior · mantenha pressionado para ir à música anterior da lista';

  @override
  String get playerNextSectionSong =>
      'Próxima seção · mantenha pressionado para ir à próxima música da lista';

  @override
  String get playerPreviousSong => 'Música anterior';

  @override
  String get playerNextSong => 'Próxima música';

  @override
  String get editorTitle => 'Editar música';

  @override
  String get editorTitleField => 'Título da música';

  @override
  String get editorArtistField => 'Artista';

  @override
  String get editorAlbumField => 'Álbum';

  @override
  String get editorLyricsField => 'Letra';

  @override
  String get editorChordsField => 'Acordes';

  @override
  String get editorKeyField => 'Tom';

  @override
  String get editorCapoField => 'Capotraste';

  @override
  String get editorTuningField => 'Afinação';

  @override
  String get editorTempoField => 'Andamento';

  @override
  String get editorDurationField => 'Duração';

  @override
  String get editorTimeSignatureField => 'Fórmula de compasso';

  @override
  String get editorLanguageField => 'Idioma';

  @override
  String get editorYearField => 'Ano';

  @override
  String get editorComposerField => 'Compositor';

  @override
  String get editorLyricistField => 'Autor da letra';

  @override
  String get editorCopyrightField => 'Direitos autorais';

  @override
  String get editorLicenseField => 'Licença';

  @override
  String get songInfoSources => 'Fontes e créditos';

  @override
  String get searchMatchSameSong => 'Mesma música; gravação não confirmada';

  @override
  String get searchMatchNeedsAgreement =>
      'A letra da cifra precisa ser confirmada';

  @override
  String get searchMatchDifferentLyrics =>
      'A letra é diferente da música selecionada';

  @override
  String get searchMatchCombinedSources =>
      'Detalhes combinados de várias fontes';

  @override
  String get searchCombinedLabel => 'Combinado';

  @override
  String searchSongMatchCount(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count correspondências de músicas',
      one: '1 correspondência de música',
      zero: '0 correspondências de músicas',
    );
    return '$_temp0';
  }

  @override
  String searchSourceVersionsCount(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count versões de fonte',
      one: '1 versão de fonte',
      zero: '0 versões de fonte',
    );
    return '$_temp0';
  }

  @override
  String get searchMatchBestAvailable => 'Melhor correspondência disponível';

  @override
  String get providerDescriptionUnknown => 'Fonte da música';

  @override
  String get providerDescDownloadChordProThenImport =>
      'Baixe um arquivo ChordPro da fonte e depois importe-o.';

  @override
  String get providerDescFreeAccountDownloadThenImport =>
      'Baixe o arquivo com uma conta gratuita e depois importe-o.';

  @override
  String get providerDescPublicChordSheets => 'Cifras públicas.';

  @override
  String get providerDescHistoricalTextPerWorkLicense =>
      'Letras históricas licenciadas por obra.';

  @override
  String get providerDescLicensedCatalog => 'Catálogo de letras licenciadas.';

  @override
  String get providerDescOriginalSongsCcBy =>
      'Músicas originais sob licença Creative Commons BY.';

  @override
  String get providerDescPerSongLicense => 'Letras licenciadas por música.';

  @override
  String get providerDescRecordingMetadataOnly =>
      'Somente detalhes da gravação e do lançamento.';

  @override
  String get providerDescCompositionMetadataOnly =>
      'Somente detalhes da composição.';

  @override
  String get providerDescExactFileArtworkOnly =>
      'Capas apenas para correspondências exatas de gravação.';

  @override
  String get providerCapabilityLyrics => 'Letras';

  @override
  String get providerCapabilityChords => 'Acordes';

  @override
  String get providerCapabilityTiming => 'Letras sincronizadas';

  @override
  String get providerCapabilitySearch => 'Pesquisa';

  @override
  String get providerCapabilityMetadata => 'Detalhes da música';

  @override
  String get editorArtworkField => 'Link da capa';

  @override
  String get editorLyricsHint =>
      'Acordes entre colchetes [C]; marcadores de seção em linhas separadas.';

  @override
  String get editorSave => 'Salvar alterações';

  @override
  String get editorSaved => 'Alterações salvas.';

  @override
  String get editorSaveFailed => 'Não foi possível salvar as alterações.';

  @override
  String get editorSaveConflict =>
      'A música foi alterada em outro lugar. Suas alterações foram salvas como uma cópia separada.';

  @override
  String get editorUnsavedTitle => 'Descartar alterações?';

  @override
  String get editorUnsavedMessage => 'Suas alterações não foram salvas.';

  @override
  String get editorFieldRequired => 'Digite o título da música.';

  @override
  String get settingsTitle => 'Configurações';

  @override
  String get settingsAppearance => 'Aparência';

  @override
  String get settingsTheme => 'Tema';

  @override
  String get settingsThemeSystem => 'Usar configuração do dispositivo';

  @override
  String get settingsThemeLight => 'Claro';

  @override
  String get settingsThemeDark => 'Escuro';

  @override
  String get settingsColorPalette => 'Paleta de cores';

  @override
  String get settingsFont => 'Fonte';

  @override
  String get settingsTextSize => 'Tamanho do texto';

  @override
  String get settingsLyricsPreview => 'Prévia das letras';

  @override
  String get settingsPlayer => 'Reprodutor de letras';

  @override
  String get settingsLyricHighlight => 'Destaque da linha atual';

  @override
  String get settingsHighlightBackgroundUnderline => 'Fundo + sublinhado';

  @override
  String get settingsHighlightBackground => 'Fundo';

  @override
  String get settingsHighlightUnderline => 'Sublinhado';

  @override
  String get settingsHighlightContrast => 'Cor de texto contrastante';

  @override
  String get settingsHighlightNone => 'Nenhum';

  @override
  String get settingsDefaultShowChords => 'Mostrar acordes por padrão';

  @override
  String get settingsDefaultAutoscroll =>
      'Iniciar rolagem automática das letras';

  @override
  String get settingsDefaultTiming => 'Modo de rolagem padrão';

  @override
  String get settingsLanguage => 'Idioma do app';

  @override
  String get settingsLanguageSystem => 'Usar idioma do dispositivo';

  @override
  String get settingsLanguageEnglish => 'Inglês';

  @override
  String get settingsLanguageBulgarian => 'Búlgaro';

  @override
  String get settingsLanguageUkrainian => 'Ucraniano';

  @override
  String get settingsSources => 'Fontes de letras';

  @override
  String settingsSourceEnabled(String source) {
    return 'Ativar fonte $source';
  }

  @override
  String get settingsSourceRefresh => 'Atualizar lista de fontes';

  @override
  String get settingsSourcesUpdated => 'Fontes atualizadas.';

  @override
  String get settingsSourcesUpdateFailed =>
      'Não foi possível atualizar as fontes.';

  @override
  String get settingsImport => 'Importar músicas';

  @override
  String get settingsImportChordPro => 'Importar arquivo ChordPro';

  @override
  String get settingsImportSetlist => 'Importar arquivo de lista';

  @override
  String get settingsImportSuccess => 'Importação concluída.';

  @override
  String get settingsImportFailed => 'Não foi possível importar este arquivo.';

  @override
  String get settingsImportUnsupported =>
      'Este tipo de arquivo não é compatível.';

  @override
  String get settingsShareSong => 'Compartilhar como ChordPro';

  @override
  String get settingsSharePdf => 'Compartilhar como PDF';

  @override
  String get settingsCopySong => 'Copiar para a área de transferência';

  @override
  String get settingsPrintSong => 'Imprimir apenas a música';

  @override
  String get settingsPrintSetlist => 'Imprimir lista com letras';

  @override
  String get settingsExportFailed => 'Não foi possível preparar o arquivo.';

  @override
  String get settingsCopied => 'Copiado para a área de transferência.';

  @override
  String get settingsAbout => 'Sobre';

  @override
  String get settingsPrivacy => 'Privacidade';

  @override
  String get settingsLegal => 'Informações legais';

  @override
  String get settingsClearHistory => 'Limpar histórico';

  @override
  String get settingsClearHistoryConfirm =>
      'Limpa a atividade recente de músicas e listas. Mantém as músicas guardadas, os favoritos, as listas e as definições.';

  @override
  String get settingsHistoryCleared => 'Histórico limpo.';

  @override
  String get accountTitle => 'Conta e sincronização';

  @override
  String get accountICloudBenefits =>
      'Use sua Conta Apple para sincronizar músicas e setlists de forma privada com o iCloud. Depois de conectar, as alterações serão sincronizadas automaticamente.';

  @override
  String get accountICloudUnavailable =>
      'O iCloud está indisponível. Verifique sua Conta Apple e o acesso ao iCloud nos ajustes do sistema e tente novamente.';

  @override
  String get accountConnectICloud => 'Conectar iCloud';

  @override
  String get accountDisconnectICloud => 'Desconectar iCloud';

  @override
  String get accountUnavailable =>
      'A sincronização requer uma versão do Singbook configurada para login com o Google. Esta versão mantém suas músicas apenas neste dispositivo.';

  @override
  String get accountSyncNow => 'Sincronizar agora';

  @override
  String get accountConnected =>
      'Conectado. Escolha “Sincronizar agora” para atualizar seu backup.';

  @override
  String get accountSignIn => 'Conectar conta';

  @override
  String get accountSignOut => 'Sair';

  @override
  String get accountChange => 'Trocar conta';

  @override
  String get accountSignedOut => 'Desconectado';

  @override
  String get accountSyncing => 'Sincronizando sua biblioteca…';

  @override
  String get accountSynced => 'Biblioteca sincronizada.';

  @override
  String get accountSyncFailed =>
      'Não foi possível sincronizar sua biblioteca.';

  @override
  String get accessibilityFavorite => 'Favorita';

  @override
  String get accessibilityNotFavorite => 'Não é favorita';

  @override
  String get accessibilitySearchField => 'Pesquisar músicas';

  @override
  String get accessibilityClearSearch => 'Limpar texto de pesquisa';

  @override
  String accessibilitySongMenu(String song) {
    return 'Ações para $song';
  }

  @override
  String accessibilitySetlistMenu(String setlist) {
    return 'Ações para $setlist';
  }

  @override
  String accessibilityExpandSetlist(String setlist) {
    return 'Expandir músicas em $setlist';
  }

  @override
  String accessibilityCollapseSetlist(String setlist) {
    return 'Recolher músicas em $setlist';
  }

  @override
  String accessibilityPlaybackProgress(int percent) {
    return 'Progresso da reprodução, $percent por cento';
  }

  @override
  String accessibilityTimeline(String date) {
    return 'Linha do tempo do histórico, $date';
  }

  @override
  String get loading => 'Carregando…';

  @override
  String get loadingSongs => 'Carregando músicas…';

  @override
  String get loadingSetlists => 'Carregando listas…';

  @override
  String get errorGeneric => 'Algo deu errado.';

  @override
  String get errorOffline => 'Parece que você está sem conexão.';

  @override
  String get errorPermission => 'É necessária uma permissão para continuar.';

  @override
  String get emptyFiltered => 'Nenhum item corresponde a estes filtros.';

  @override
  String get unknownValue => 'Desconhecido';

  @override
  String get durationUnknown => 'Duração desconhecida';

  @override
  String get metadataNotSet => 'Não definido';

  @override
  String get dateToday => 'Hoje';

  @override
  String get dateYesterday => 'Ontem';

  @override
  String daySongCount(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count músicas',
      one: '1 música',
      zero: 'Nenhuma música',
    );
    return '$_temp0';
  }

  @override
  String get settingsPaletteNavy => 'Azul-marinho';

  @override
  String get settingsPaletteSage => 'Verde-sálvia';

  @override
  String get settingsPaletteOcean => 'Oceano';

  @override
  String get settingsPaletteClay => 'Argila';

  @override
  String get settingsPalettePlum => 'Ameixa';

  @override
  String get settingsFontSystem => 'Sistema';

  @override
  String get settingsFontSerif => 'Serifada';

  @override
  String get settingsFontMonospace => 'Monoespaçada';

  @override
  String get settingsLyricsPreviewExample =>
      'Quando a manhã chegar, cantaremos novamente.';

  @override
  String get settingsPreviewSongTitle => 'Canção da manhã';

  @override
  String get settingsPreviewArtist => 'Arranjo de exemplo';

  @override
  String get settingsPreviewCurrentLine => 'Quando a manhã chegar';

  @override
  String get settingsPreviewNextLine => 'Cantaremos novamente.';

  @override
  String get settingsPlayerSections => 'Títulos das seções';

  @override
  String get settingsPlayerControls => 'Painel de reprodução';

  @override
  String get settingsPlayerAutoscroll => 'Rolagem automática';

  @override
  String get settingsSystemShort => 'Dispositivo';

  @override
  String searchDiscoveryProgress(int checked, int total) {
    return 'Verificando fontes de letras: $checked de $total concluídas.';
  }

  @override
  String get searchDiscoveryNoLyrics => 'Nenhuma letra utilizável encontrada.';

  @override
  String get searchDiscoveryNoLyricsDetails =>
      'A música selecionada foi verificada nas fontes ativadas, mas nenhuma delas forneceu uma versão de letra utilizável.';

  @override
  String get searchDiscoveryError =>
      'Não foi possível verificar as fontes de letras.';

  @override
  String get searchDiscoveryRetry => 'Pesquisar letras novamente';

  @override
  String searchSourcesUnavailableCount(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count fontes indisponíveis',
      one: '1 fonte indisponível',
      zero: '0 fontes indisponíveis',
    );
    return '$_temp0';
  }

  @override
  String get searchErrorDetails => 'Verifique sua conexão e tente novamente.';

  @override
  String get searchProviderChecks => 'Verificações das fontes';

  @override
  String get searchProviderPending => 'Verificando';

  @override
  String get searchProviderFound => 'Correspondência encontrada';

  @override
  String get searchProviderRejected => 'Não corresponde';

  @override
  String get searchProviderFailed => 'Falha na verificação';

  @override
  String get searchProviderUnavailable => 'Nenhuma letra utilizável';

  @override
  String get searchCatalogFilterHint =>
      'Selecione uma música para filtrar versões da letra por acordes, sincronização ou idioma.';

  @override
  String get startupErrorTitle => 'Não foi possível abrir sua biblioteca.';

  @override
  String setlistCopyName(String name) {
    return 'Cópia de $name';
  }

  @override
  String get setlistSongMissing => 'Música ausente';

  @override
  String get settingsImportTooLarge =>
      'Este arquivo é grande demais para importar.';

  @override
  String songsJumpToLetter(String letter) {
    return 'Ir para $letter';
  }

  @override
  String get actionDiscard => 'Descartar';

  @override
  String get editorKeepEditing => 'Continuar editando';

  @override
  String get settingsDefaultShowChordsHint =>
      'Mostrar os acordes acima da letra quando a música tiver acordes.';

  @override
  String get settingsDefaultAutoscrollHint =>
      'As letras rolam junto com a música. Não é usado no modo de rolagem manual.';

  @override
  String get accountUnavailableTitle => 'Sincronização não configurada';

  @override
  String get accountSignedOutBenefits =>
      'Ao conectar o Google Drive, sua biblioteca é sincronizada. Depois, as alterações nas músicas são sincronizadas automaticamente.';

  @override
  String get accountManualSyncHint =>
      'Você também pode tocar em Sincronizar agora para sincronizar sua biblioteca.';

  @override
  String get accountSignInWithGoogle => 'Entrar com o Google';

  @override
  String get accountWorking => 'Processando…';

  @override
  String get accountNeverSynced => 'Nunca sincronizada';

  @override
  String get accountSyncedJustNow => 'Sincronizada agora mesmo';

  @override
  String accountSyncedMinutesAgo(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: 'Sincronizada há $count minutos',
      one: 'Sincronizada há 1 minuto',
    );
    return '$_temp0';
  }

  @override
  String accountSyncedHoursAgo(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: 'Sincronizada há $count horas',
      one: 'Sincronizada há 1 hora',
    );
    return '$_temp0';
  }

  @override
  String accountSyncedDaysAgo(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: 'Sincronizada há $count dias',
      one: 'Sincronizada há 1 dia',
    );
    return '$_temp0';
  }

  @override
  String accountConflictsTitle(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count alterações conflitantes salvas como cópias',
      one: '1 alteração conflitante salva como cópia',
    );
    return '$_temp0';
  }

  @override
  String get accountConflictsBody =>
      'A mesma música ou lista foi editada em dois lugares. Nada foi perdido: a outra versão foi salva como uma cópia separada.';

  @override
  String get accountReviewConflicts => 'Revisar cópias';

  @override
  String get songsConflictFilterActive => 'Exibindo apenas cópias em conflito';

  @override
  String get songsConflictFilterClear => 'Mostrar todas as músicas';

  @override
  String get songsConflictBadge => 'Cópia em conflito';

  @override
  String get songsConflictEmpty => 'Nenhuma cópia em conflito.';

  @override
  String get accountAutoSync => 'Sincronizar automaticamente';

  @override
  String get accountAutoSyncHint =>
      'A sincronização ocorre após conectar e após adicionar, editar ou remover uma música.';

  @override
  String get accountDriveFolder => 'Pasta da biblioteca do Google Drive';

  @override
  String get accountPrivateDriveFolder => 'Pasta privada do Singbook';

  @override
  String get accountChooseDriveFolder => 'Escolha a pasta';

  @override
  String get accountDriveFolderMoveTitle => 'Mover sua biblioteca de Singbook?';

  @override
  String get accountDriveFolderMoveBody =>
      'Escolha uma pasta visível do Google Drive. O Singbook irá copiar e verificar suas músicas e setlists antes de mudar para ele. Os arquivos originais permanecem no local anterior como backup. Outros arquivos são deixados sozinhos. Os arquivos ChordPro importados para esta pasta são adotados para sincronização e recebem metadados do Singbook.';

  @override
  String get accountImportChordPro => 'Importar ChordPro do Drive';

  @override
  String get syncErrorFolderPickerUnavailable =>
      'A seleção da pasta do Drive não está disponível';

  @override
  String get syncErrorFolderPickerUnavailableHint =>
      'Escolha uma pasta visível do Drive com o seletor do Google Drive em um dispositivo compatível.';

  @override
  String get syncErrorDriveFolderMissing =>
      'A pasta Singbook Drive não está disponível';

  @override
  String get syncErrorDriveFolderMissingHint =>
      'Escolha a pasta novamente ou restaure-a no Google Drive.';

  @override
  String get syncErrorDriveFileAuthorization =>
      'O Singbook precisa de acesso a esta pasta do Drive';

  @override
  String get syncErrorDriveFileAuthorizationHint =>
      'Escolha a pasta novamente para conceder acesso e sincronize sua biblioteca.';

  @override
  String get syncErrorFolderMigration =>
      'A biblioteca ainda não pôde ser movida';

  @override
  String get syncErrorFolderMigrationHint =>
      'Sua biblioteca anterior ainda está segura. Verifique a conexão e escolha a pasta novamente para tentar novamente.';

  @override
  String get syncErrorVisibleFolderRequired =>
      'Escolha primeiro uma pasta visível do Drive';

  @override
  String get syncErrorVisibleFolderRequiredHint =>
      'É necessária uma pasta de biblioteca visível antes de importar arquivos do Drive.';

  @override
  String get accountSignOutTitle => 'Sair desta conta?';

  @override
  String get accountSignOutBody =>
      'Suas músicas e listas continuam neste dispositivo. Elas não terão backup nem serão sincronizadas até você entrar novamente.';

  @override
  String get accountSignInAgain => 'Entrar novamente';

  @override
  String get accountChooseAction => 'Escolha como continuar';

  @override
  String get accountChangedTitle => 'Outra conta do Google';

  @override
  String get accountChangedBody =>
      'Este dispositivo foi sincronizado pela última vez com outra conta do Google. Escolha o que fazer com as músicas e listas deste dispositivo.';

  @override
  String get accountChangedMerge => 'Mesclar com a nova conta';

  @override
  String get accountChangedMergeHint =>
      'Mantenha tudo neste dispositivo e adicione à nova conta.';

  @override
  String get accountChangedReplace =>
      'Substituir pela biblioteca da nova conta';

  @override
  String get accountChangedReplaceHint =>
      'As músicas deste dispositivo que não estiverem na nova conta serão removidas.';

  @override
  String get accountChangedSignOut => 'Cancelar e sair';

  @override
  String get accountStatusSignedOut => 'Conta e sincronização: desconectado';

  @override
  String get accountStatusSignedIn => 'Conta e sincronização: conectado';

  @override
  String get accountStatusSyncing => 'Conta e sincronização: sincronizando';

  @override
  String get accountStatusSynced =>
      'Conta e sincronização: biblioteca atualizada';

  @override
  String get accountStatusError =>
      'Conta e sincronização: problema, toque para revisar';

  @override
  String get accountNoticeConflicts =>
      'Algumas músicas foram editadas em dois lugares. As cópias foram mantidas.';

  @override
  String get accountNoticeSignedIn => 'Conectado.';

  @override
  String get accountNoticeSignedOut =>
      'Desconectado. Suas músicas continuam neste dispositivo.';

  @override
  String get syncErrorNotConfigured =>
      'A sincronização não está configurada nesta versão.';

  @override
  String get syncErrorNotConfiguredHint =>
      'Use uma versão do Singbook configurada para login com o Google.';

  @override
  String get syncErrorOAuthClientConfiguration =>
      'O Google rejeitou a configuração de início de sessão desta versão.';

  @override
  String get syncErrorOAuthClientConfigurationHint =>
      'Confirme se o ID OAuth configurado pertence ao cliente para computador do Singbook.';

  @override
  String get syncErrorNotSignedIn => 'Você não está conectado.';

  @override
  String get syncErrorNotSignedInHint =>
      'Entre para sincronizar sua biblioteca.';

  @override
  String get syncErrorAuthorizationRequired =>
      'O Google precisa que você entre novamente.';

  @override
  String get syncErrorAuthorizationRequiredHint =>
      'Entre novamente para continuar a sincronização. Suas músicas estão seguras neste dispositivo.';

  @override
  String get syncErrorAccessDenied =>
      'O Singbook não tem permissão para usar o Google Drive.';

  @override
  String get syncErrorAccessDeniedHint =>
      'Entre novamente e permita o acesso ao Drive quando solicitado.';

  @override
  String get syncErrorRateLimited =>
      'O Google está limitando as solicitações no momento.';

  @override
  String get syncErrorRateLimitedHint =>
      'Aguarde alguns minutos e tente novamente.';

  @override
  String get syncErrorStorageFull => 'Seu Google Drive está cheio.';

  @override
  String get syncErrorStorageFullHint =>
      'Libere espaço no Drive e tente novamente.';

  @override
  String get syncErrorNetwork => 'Não foi possível acessar o Google.';

  @override
  String get syncErrorNetworkHint =>
      'Verifique sua conexão com a internet e tente novamente.';

  @override
  String get syncErrorAccountChanged => 'Outra conta do Google foi usada.';

  @override
  String get syncErrorAccountChangedHint =>
      'Escolha se deseja mesclar a biblioteca deste dispositivo com a conta ou substituí-la.';

  @override
  String get syncErrorRemoteLibraryTooLarge =>
      'Sua biblioteca sincronizada é grande demais para o Singbook.';

  @override
  String get syncErrorRemoteLibraryTooLargeHint =>
      'Remova algumas músicas ou listas da biblioteca sincronizada e tente novamente.';

  @override
  String get syncErrorSignInFailed => 'O login não foi concluído.';

  @override
  String get syncErrorSignInFailedHint => 'Tente entrar novamente.';

  @override
  String get syncErrorGeneric => 'Não foi possível sincronizar sua biblioteca.';

  @override
  String get syncErrorGenericHint =>
      'Tente novamente daqui a pouco. Suas músicas continuam seguras neste dispositivo.';

  @override
  String get editorDurationInvalid =>
      'Digite segundos ou minutos e segundos, por exemplo 3:45.';

  @override
  String get editorNumberInvalid => 'Digite um número.';

  @override
  String get accountReplaceConfirmTitle => 'Excluir as músicas locais?';

  @override
  String get accountReplaceConfirmBody =>
      'As músicas e listas deste dispositivo que não estão na nova conta serão excluídas permanentemente. Não é possível desfazer.';

  @override
  String get accountReplaceConfirmAction => 'Excluir e substituir';

  @override
  String get accountSuspiciousTitle => 'Faltam itens no Google Drive';

  @override
  String accountSuspiciousBody(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other:
          '$count itens sincronizados anteriormente por este dispositivo estão ausentes do Google Drive.',
      one:
          '$count item sincronizado anteriormente por este dispositivo está ausente do Google Drive.',
    );
    return '$_temp0 Isso pode acontecer se os dados do app tiverem sido apagados nas configurações do Google. Nada foi excluído ainda.';
  }

  @override
  String get accountSuspiciousDelete => 'Excluir também aqui';

  @override
  String get accountSuspiciousKeep =>
      'Manter minhas músicas e enviá-las novamente';

  @override
  String accountSuspiciousDeleteConfirmTitle(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: 'Excluir $count itens deste dispositivo?',
      one: 'Excluir $count item deste dispositivo?',
    );
    return '$_temp0';
  }

  @override
  String get accountSuspiciousDeleteConfirmBody =>
      'Estas músicas e listas serão excluídas permanentemente deste dispositivo. Não é possível desfazer.';

  @override
  String get accountSuspiciousDeleteConfirmAction =>
      'Excluir deste dispositivo';

  @override
  String get syncErrorRemoteListingSuspicious =>
      'Faltam itens no Google Drive.';

  @override
  String get syncErrorRemoteListingSuspiciousHint =>
      'Nada foi excluído. Escolha se quer excluí-los também aqui ou enviá-los novamente.';

  @override
  String get syncErrorRemoteChanged =>
      'O Google Drive mudou durante a sincronização.';

  @override
  String get syncErrorRemoteChangedHint =>
      'Nada foi perdido. Sincronize novamente para obter as alterações mais recentes.';

  @override
  String get syncErrorInvalidLocalData =>
      'Não foi possível sincronizar alguns dados deste dispositivo.';

  @override
  String get syncErrorInvalidLocalDataHint =>
      'Não foi possível ler uma música ou lista. Importe-a ou crie-a novamente e sincronize.';

  @override
  String get syncErrorNoAccountChange =>
      'Não há nenhuma alteração de conta para resolver.';

  @override
  String get syncErrorNoAccountChangeHint =>
      'Sincronize novamente para continuar.';

  @override
  String get accountSyncWarningTitle =>
      'Sincronizado, mas alguns arquivos foram ignorados';

  @override
  String get accountSyncWarningBody =>
      'Alguns arquivos não puderam ser usados e foram deixados como estavam. O restante está atualizado.';

  @override
  String get accountSyncWarningTooLarge =>
      'Um arquivo era grande demais para ser sincronizado e foi ignorado. O restante está atualizado.';

  @override
  String get accountSyncWarningInvalid =>
      'Um arquivo não pôde ser lido e foi ignorado. O restante está atualizado.';

  @override
  String get accountNoticeSyncSkipped =>
      'Sincronizado. Alguns arquivos foram ignorados.';

  @override
  String get settingsExportPdfTooLarge =>
      'Este PDF ficaria grande demais. Tente com menos músicas ou compartilhe como texto.';

  @override
  String get settingsTimingTooLarge =>
      'Os dados de temporização são grandes demais (mais de 3 MB).';

  @override
  String get settingsImportDuplicateSongId =>
      'Este backup inclui a mesma música duas vezes, então nada foi importado.';

  @override
  String get setlistSaveConflict =>
      'A lista de músicas foi alterada em outro lugar. Suas alterações foram salvas como uma cópia separada.';

  @override
  String get sectionVerse => 'Estrofe';

  @override
  String get sectionChorus => 'Refrão';

  @override
  String get sectionBridge => 'Ponte';

  @override
  String get sectionIntro => 'Intro';

  @override
  String get sectionOutro => 'Outro';

  @override
  String get sectionPreChorus => 'Pré-refrão';

  @override
  String get sectionPostChorus => 'Pós-refrão';

  @override
  String get sectionInstrumental => 'Instrumental';

  @override
  String get sectionInterlude => 'Interlúdio';

  @override
  String get sectionSolo => 'Solo';

  @override
  String get sectionRefrain => 'Estribilho';

  @override
  String get sectionHook => 'Gancho';

  @override
  String get sectionBreakdown => 'Breakdown';

  @override
  String get sectionCoda => 'Coda';

  @override
  String get sectionTag => 'Tag';

  @override
  String get sectionEnding => 'Final';

  @override
  String searchReadyVersions(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count Versões disponíveis',
      one: '1 versão disponível',
      zero: '0 Versões disponíveis',
    );
    return '$_temp0';
  }

  @override
  String searchUnavailableVersions(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count Versões indisponíveis',
      one: '1 versão indisponível',
      zero: '0 Versões indisponíveis',
    );
    return '$_temp0';
  }

  @override
  String get searchJumpSection => 'Ir para a seção';

  @override
  String get searchVersionDetails => 'Detalhes da versão';

  @override
  String get searchSelectedRecording => 'Gravação selecionada';

  @override
  String get searchVersionDuration => 'Duração da versão';

  @override
  String get searchSourceOptions => 'Opções da fonte';

  @override
  String get actionUndo => 'Desfazer';

  @override
  String setlistEntryRemoved(String song) {
    return '$song foi removida da lista de músicas';
  }

  @override
  String get backupTitle => 'Cópia de segurança e restauro';

  @override
  String get backupExport => 'Exportar cópia de segurança';

  @override
  String get backupSaveToDevice => 'Guardar cópia de segurança no dispositivo';

  @override
  String get backupRestore => 'Restaurar cópia de segurança';

  @override
  String get backupIncludePreferences => 'Incluir preferências da aplicação';

  @override
  String get backupRestorePreferences => 'Restaurar preferências da aplicação';

  @override
  String get backupMerge => 'Adicionar a esta biblioteca';

  @override
  String get backupMergeHint =>
      'Manter as alterações locais e adicionar músicas e listas desta cópia de segurança.';

  @override
  String get backupReplace => 'Substituir esta biblioteca';

  @override
  String get backupReplaceHint =>
      'Substituir todas as músicas e listas deste dispositivo pelo conteúdo desta cópia de segurança.';

  @override
  String backupSummary(int songs, int setlists, int conflicts) {
    return 'Músicas: $songs · Listas: $setlists · Conflitos: $conflicts';
  }

  @override
  String get backupFailed =>
      'Não foi possível concluir esta operação. Tente novamente.';

  @override
  String get backupRestored => 'Cópia de segurança restaurada.';

  @override
  String get backupLocalHint =>
      'Guarde uma cópia da sua biblioteca. As credenciais da conta e os cookies de consentimento nunca são incluídos.';

  @override
  String get backupReplaceConfirm =>
      'Substituir a biblioteca atual? Esta ação não pode ser desfeita.';

  @override
  String get searchCheckOperations => 'Operações';

  @override
  String get searchCheckCode => 'Código do resultado';

  @override
  String get searchCheckQueued => 'Aguardando a verificação desta fonte.';

  @override
  String get searchCheckFetch => 'Carregar letra';

  @override
  String get searchCheckValidate => 'Verificar correspondência da música';

  @override
  String get searchCheckCorroborate => 'Verificar concordância da letra';

  @override
  String get searchCheckCompleted => 'Concluído';

  @override
  String get searchCheckTimeout => 'A fonte não respondeu a tempo.';

  @override
  String get searchCheckBlocked => 'A fonte bloqueou a solicitação.';

  @override
  String get searchCheckRateLimited =>
      'A fonte está limitando as solicitações. Tente novamente mais tarde.';

  @override
  String get searchCheckNetwork =>
      'Não foi possível acessar a fonte. Verifique sua conexão.';

  @override
  String get searchCheckInvalid => 'A fonte retornou uma resposta ilegível.';

  @override
  String get searchCheckNotConfigured =>
      'Esta fonte não está configurada nesta versão.';

  @override
  String get searchCheckNoLyrics =>
      'Nenhuma letra correspondente foi encontrada.';

  @override
  String get searchCheckFailed => 'Não foi possível concluir esta operação.';

  @override
  String get searchCheckNoHistory =>
      'Nenhuma verificação de fonte foi realizada para esta comparação.';

  @override
  String get searchVersionCredits => 'Créditos';

  @override
  String get searchVersionMediaLinks => 'Links relacionados';

  @override
  String get searchCheckCancelled => 'Cancelado';

  @override
  String get searchCheckAmbiguous =>
      'Foram encontradas várias correspondências. Esta fonte precisa de uma gravação mais específica.';

  @override
  String get searchCheckIdentity =>
      'Esta fonte precisa de um identificador da gravação ou da obra.';

  @override
  String get searchCheckExtraction =>
      'A fonte respondeu, mas não foi possível extrair a letra.';

  @override
  String get searchCheckBusy =>
      'Esta fonte está ocupada. Tente novamente mais tarde.';

  @override
  String get searchCheckSelection =>
      'Escolha um resultado específico desta fonte.';

  @override
  String get playerChordsNone => 'Nenhum';

  @override
  String get editorCustomValue => 'Outro…';

  @override
  String get editorStandardTuning => 'Afinação padrão';

  @override
  String get editorExampleVerse =>
      '[C]Um novo dia nos [G]chama,\n[Am]seguimos a luz de volta para [F]casa.';

  @override
  String get editorExampleChorus =>
      '[F]Vamos cantar esta canção [C]juntos,\n[G]que a melodia nos leve [C]adiante.';

  @override
  String get editorExampleBridge =>
      '[Am]Mais uma linha, um pouco [F]mais perto.';

  @override
  String get playerEstimatedKey => 'Tonalidade estimada';

  @override
  String get songsLibraryView => 'Biblioteca';

  @override
  String get settingsStartupView => 'Iniciar em';

  @override
  String get settingsStartupViewHint =>
      'Escolha a vista de músicas apresentada quando a aplicação é aberta.';

  @override
  String get settingsStartupLastView => 'Última vista aberta';

  @override
  String get playerFullScreen => 'Tela cheia';

  @override
  String get playerExitFullScreen => 'Sair da tela cheia';

  @override
  String get playerExpandControls => 'Mostrar controlos de reprodução';

  @override
  String get playerCollapseControls => 'Ocultar controlos de reprodução';

  @override
  String get settingsShowSections => 'Mostrar títulos das secções';

  @override
  String get settingsShowSectionsHint =>
      'Mostrar na letra os títulos dos versos, do refrão e de outras secções.';

  @override
  String get settingsShowPlayerControls => 'Mostrar controlos de reprodução';

  @override
  String get settingsShowPlayerControlsHint =>
      'Também pode tocar ou deslizar no painel do leitor para o mostrar ou ocultar.';

  @override
  String get sourceAnalysisHeading =>
      'Análise do áudio enviado (não verificada)';

  @override
  String sourceAnalysisCoverage(int shown, int total) {
    return '$shown de $total envios exibidos';
  }

  @override
  String sourceAnalysisSample(int number) {
    return 'Amostra $number';
  }

  @override
  String get sourceAnalysisEstimatedTempo => 'Tempo estimado (BPM)';

  @override
  String get shareCreditsZipAction => 'Compartilhar cifra com créditos (ZIP)';

  @override
  String get shareCreditsZipDisclosure =>
      'O ZIP contém o arquivo ChordPro completo e as evidências de fonte salvas. Ele pode incluir URLs privadas ou assinadas e outros metadados salvos. Os créditos abrangem apenas as fontes do Open Source Orchestrator identificadas. Outras fontes e obras individuais podem exigir permissão separada.';

  @override
  String get shareCreditsZipConfirm => 'Compartilhar ZIP';

  @override
  String get shareCreditsZipUnavailable =>
      'Não é possível criar os créditos: a atribuição da fonte está ausente ou inconsistente. A música não foi alterada.';

  @override
  String get shareCreditsZipScrollNotice => 'Role para ler o aviso completo.';

  @override
  String get cdcatTrack => 'Faixa de lançamento do CDCat';

  @override
  String get cdcatScope => 'A identidade da gravação não foi verificada';

  @override
  String get cdcatMetadataUnverified =>
      'Os metadados da faixa de lançamento não foram verificados';

  @override
  String get cdcatLicense => 'Metadados: CC BY-SA 4.0 · colaboradores do CDCat';

  @override
  String get cdcatArtist => 'Crédito do artista';

  @override
  String get cdcatVocals => 'Vocais';

  @override
  String get cdcatComposer => 'Compositor';

  @override
  String get cdcatLyricist => 'Letrista';

  @override
  String get cdcatArranger => 'Arranjador';

  @override
  String get songInfoEvidenceOmitted =>
      'Outras evidências de fonte salvas não são exibidas aqui.';

  @override
  String get ndlArchiveTitle => 'Arquivo de gravações da NDL';

  @override
  String get ndlArchiveMetadataNotice =>
      'Este instantâneo contém metadados bibliográficos de domínio público da Biblioteca Nacional da Dieta do Japão. As declarações históricas de acesso e direitos autorais descrevem os registros arquivados e não concedem direitos atuais de acesso ou reutilização.';

  @override
  String get ndlArchiveTitleQuery => 'Título da gravação';

  @override
  String get ndlArchiveSearch => 'Pesquisar no arquivo';

  @override
  String get ndlArchiveLoading => 'Pesquisando no arquivo';

  @override
  String get ndlArchiveLoadError =>
      'Não foi possível pesquisar no arquivo local.';

  @override
  String get ndlArchiveRetry => 'Tentar novamente';

  @override
  String get ndlArchiveQueryTooLong =>
      'Digite um título com até 256 caracteres.';

  @override
  String get ndlArchiveNoMatches => 'Nenhuma gravação correspondente.';

  @override
  String ndlArchiveResultCount(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count resultados exibidos',
      one: '1 resultado exibido',
    );
    return '$_temp0';
  }

  @override
  String ndlArchiveSnapshot(String snapshotId) {
    return 'Instantâneo do arquivo $snapshotId';
  }

  @override
  String get ndlArchiveDocumentation =>
      'Abrir a documentação do conjunto de dados da NDL';

  @override
  String get ndlArchiveContributors => 'Colaboradores';

  @override
  String get ndlArchivePublisher => 'Editora';

  @override
  String get ndlArchivePublicationDate => 'Data de publicação';

  @override
  String get ndlArchiveProductNumber => 'Número do produto';

  @override
  String get ndlArchiveGenre => 'Gênero';

  @override
  String get ndlArchiveHistoricalAccess => 'Declaração histórica de acesso';

  @override
  String get ndlArchiveHistoricalCopyright =>
      'Declaração histórica de direitos autorais';

  @override
  String ndlArchiveOpenItem(String pid) {
    return 'Abrir o registro NDL $pid';
  }

  @override
  String get ndlArchiveLinkError => 'Não foi possível abrir o link da NDL.';
}
