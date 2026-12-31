# DietApp

App de dieta: calcula os gramas de cada alimento pelas calorias do dia, com trocas equivalentes, cálculo de calorias, medidas (dobras, % de gordura, massa livre de gordura), receitas em vídeo e área de administração para o nutricionista.

- `index.html`: o app inteiro (abre em qualquer navegador).
- `config.js`: endereço e chave pública do Supabase.
- `supabase/schema.sql`: banco de dados e regras de segurança.

Sem `config.js` preenchido, o app abre na **demonstração para nutricionistas** (pacientes fictícios, sem login, salva só no aparelho).

## Como colocar no ar (uma vez só)

### 1. Supabase (banco de dados e login)
1. Crie uma conta grátis em https://supabase.com e clique em **New project**. Nome: `nutrigrama`. Região: **South America (São Paulo)**. Guarde a senha do banco.
2. No menu da esquerda, abra **SQL Editor**, cole todo o conteúdo de `supabase/schema.sql`, troque `EMAIL_DO_TERSO@gmail.com` e `EMAIL_DO_RAFAEL@gmail.com` pelos e-mails Google de vocês e clique em **Run**.
3. Abra **Project Settings > API** e copie o **Project URL** e a chave **anon public**. Cole os dois em `config.js`.

### 2. Google (botão "Entrar com Google")
1. Em https://console.cloud.google.com crie um projeto `DietApp`.
2. **APIs e serviços > Tela de consentimento OAuth**: tipo **Externo**, nome do app DietApp, seu e-mail de suporte. Salve e **publique** o app.
3. **APIs e serviços > Credenciais > Criar credenciais > ID do cliente OAuth**, tipo **Aplicativo da Web**. Em **URIs de redirecionamento autorizados**, cole o endereço que o Supabase mostra em **Authentication > Providers > Google** (termina em `/auth/v1/callback`).
4. Copie o **ID do cliente** e a **Chave secreta** e cole no Supabase, em **Authentication > Providers > Google**. Ative e salve.

### 3. Vercel (endereço do app)
1. Crie uma conta grátis em https://vercel.com entrando com o GitHub.
2. **Add New > Project**, escolha o repositório `nutrigrama` e clique em **Deploy** (não precisa mudar nada).
3. Copie o endereço que a Vercel der (ex.: `nutrigrama.vercel.app`) e cole no Supabase em **Authentication > URL Configuration > Site URL** e em **Redirect URLs**.

Pronto: abra o endereço, entre com Google e o app está no ar. Para instalar no celular, abra o endereço no navegador e use **Adicionar à tela inicial**.

## Quem acessa o quê
- **Nutricionistas**: entram com Google, informam nome e CRN e esperam a aprovação de um administrador. Depois cadastram pacientes, montam a dieta e enviam. Cada um vê só os próprios pacientes.
- **Pacientes**: entram com Google, digitam o código do convite e autorizam o uso dos dados. Veem só a última dieta enviada, nunca o rascunho.
- **Quem usa sozinho**: entra com Google e monta a própria dieta, sem nutricionista.
- **Administradores** (os e-mails da tabela `admins`): aprovam ou suspendem nutricionistas, ajudam quem usa sozinho e publicam receitas. Não veem os pacientes dos nutricionistas.
- Para incluir outro administrador, rode no SQL Editor: `insert into admins (email, nome) values ('email@gmail.com', 'Nome');`

## Cuidados
- Medidas e dieta são dados de saúde (dados sensíveis pela LGPD). Antes de vender, publique uma política de privacidade e termos de uso, e peça o consentimento do cliente.
- O app é uma ferramenta de cálculo; a prescrição individual é do nutricionista responsável.
